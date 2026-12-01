import Foundation

/// Detects on every frame it can and embeds in parallel, without ever queueing:
/// a frame that arrives while the previous one is in work is dropped. Slow Macs
/// therefore see fewer frames instead of a growing backlog, and neither
/// `submit` nor `stop` ever waits for work in progress.
public final class FramePipeline<Buffer, Face, Vector> {
    public struct Sample {
        public let time: TimeInterval
        public let face: Face
        public let vector: Vector
    }
    /// `sample` belongs to an earlier frame: check its time.
    public struct Output {
        public let time: TimeInterval
        public let face: Face?
        public let sample: Sample?
    }

    private let detect: (Buffer) throws -> Face?
    private let embed: (Buffer, Face) throws -> Vector?
    private let embedInterval: TimeInterval
    private let detectQueue = DispatchQueue(label: "fakeid.detect", qos: .userInitiated)
    private let embedQueue = DispatchQueue(label: "fakeid.embed", qos: .userInitiated)

    private let lock = NSLock()
    private var run = 0
    private var detecting = false
    private var embedding = false
    private var lastEmbed = -Double.infinity
    private var pending: Sample?
    private var onOutput: ((Output) -> Void)?
    private var onError: ((Error) -> Void)?

    public init(embedInterval: TimeInterval = 0.08, detect: @escaping (Buffer) throws -> Face?,
                embed: @escaping (Buffer, Face) throws -> Vector?) {
        self.embedInterval = embedInterval
        self.detect = detect
        self.embed = embed
    }

    public func start(onOutput: @escaping (Output) -> Void, onError: @escaping (Error) -> Void) {
        lock.withLock {
            run += 1
            pending = nil
            lastEmbed = -.infinity
            self.onOutput = onOutput
            self.onError = onError
        }
    }

    public func stop() {
        lock.withLock {
            run += 1
            pending = nil
            onOutput = nil
            onError = nil
        }
    }

    /// Returns false if the frame was dropped.
    @discardableResult
    public func submit(_ buffer: Buffer, time: TimeInterval) -> Bool {
        let current: Int? = lock.withLock {
            guard onOutput != nil, !detecting else { return nil }
            detecting = true
            return run
        }
        guard let current else { return false }
        detectQueue.async { [self] in
            autoreleasepool { work(buffer, time, current) }
            lock.withLock { detecting = false }
        }
        return true
    }

    private func work(_ buffer: Buffer, _ time: TimeInterval, _ current: Int) {
        do {
            let face = try detect(buffer)
            var startEmbedding = false
            let (handler, sample): (((Output) -> Void)?, Sample?) = lock.withLock {
                guard run == current else { return (nil, nil) }
                let s = face == nil ? nil : pending
                pending = nil
                if face != nil, !embedding, time - lastEmbed >= embedInterval {
                    embedding = true
                    lastEmbed = time
                    startEmbedding = true
                }
                return (onOutput, s)
            }
            if startEmbedding, let face { embedLater(buffer, face, time, current) }
            handler?(Output(time: time, face: face, sample: sample))
        } catch {
            fail(error, current)
        }
    }

    private func embedLater(_ buffer: Buffer, _ face: Face, _ time: TimeInterval, _ current: Int) {
        embedQueue.async { [self] in
            autoreleasepool {
                do {
                    let v = try embed(buffer, face)
                    lock.withLock {
                        if run == current, let v { pending = Sample(time: time, face: face, vector: v) }
                    }
                } catch {
                    fail(error, current)
                }
            }
            lock.withLock { embedding = false }
        }
    }

    private func fail(_ error: Error, _ current: Int) {
        let handler = lock.withLock { run == current ? onError : nil }
        handler?(error)
    }
}
