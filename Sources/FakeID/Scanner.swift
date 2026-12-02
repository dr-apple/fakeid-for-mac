import AVFoundation
import FakeIDCore

/// One model for the whole app: loading takes seconds on older Macs.
final class SharedEmbedder {
    static let shared = SharedEmbedder()
    private let lock = NSLock()
    private var embedder: FaceEmbedder?

    /// Nil while loading. Never waits.
    var summary: String? {
        guard lock.try() else { return nil }
        defer { lock.unlock() }
        return embedder.map { "\($0.engine), \(Int($0.milliseconds)) ms" }
    }

    func embed(_ buffer: CVPixelBuffer, _ points: FacePoints) throws -> [Float] {
        try lock.withLock { try load().embed(buffer, points: points) }
    }

    func preload() {
        DispatchQueue.global(qos: .utility).async { [self] in
            do { try lock.withLock { _ = try load() } } catch { log.error("model: \(error.localizedDescription)") }
        }
    }

    private func load() throws -> FaceEmbedder {
        if let embedder { return embedder }
        guard let url = AppInfo.modelURL else { throw CocoaError(.fileNoSuchFile) }
        let e = try FaceEmbedder(modelURL: url)
        log.notice("model on \(e.engine), \(Int(e.milliseconds)) ms per face, agreement \(e.agreementWithCPU ?? -1)")
        embedder = e
        return e
    }
}

/// Camera + pipeline. start() and stop() belong on the main thread and return
/// at once; callbacks arrive on a background queue.
final class Scanner {
    typealias Pipeline = FramePipeline<CVPixelBuffer, FaceObservation, [Float]>

    let camera = Camera()
    private(set) var isRunning = false
    private let pipeline: Pipeline
    static let minFaceWidth: CGFloat = 90

    init() {
        let detector = FaceDetector()
        pipeline = Pipeline(detect: { buffer in
            guard var f = try detector.detect(in: buffer), f.widthInPixels >= Scanner.minFaceWidth else { return nil }
            f.colour = ColourMeter.measure(buffer, box: f.box)
            return f
        }, embed: { buffer, face in
            abs(face.yaw) < PoseGuide.maxYaw ? try SharedEmbedder.shared.embed(buffer, face.points) : nil
        })
    }

    func start(deviceID: String?, onFrame: @escaping (Pipeline.Output) -> Void, onError: @escaping (Error) -> Void) {
        guard !isRunning else { return }
        isRunning = true
        pipeline.start(onOutput: onFrame, onError: onError)
        camera.start(deviceID: deviceID, onFrame: { [pipeline] in pipeline.submit($0, time: $1) }, onError: onError)
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        pipeline.stop()
        camera.stop()
    }
}
