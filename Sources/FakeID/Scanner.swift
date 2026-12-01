import AVFoundation
import FakeIDCore

/// Camera + detector + embedder. One owner at a time; callbacks arrive on the
/// camera queue.
final class Scanner {
    struct Frame {
        let time: TimeInterval
        let face: FaceObservation?
        let vector: [Float]?
    }

    let camera = Camera()
    private let detector = FaceDetector()
    private var embedder: FaceEmbedder?
    private(set) var isRunning = false
    /// Two model runs per frame at most are pointless; this saves power.
    private let embedInterval: TimeInterval = 0.08
    private var lastEmbed: TimeInterval = 0

    static let minFaceWidth: CGFloat = 90
    static let maxYaw = 0.65

    /// Must be called on the main thread.
    func start(deviceID: String?, onFrame: @escaping (Frame) -> Void, onError: @escaping (Error) -> Void) {
        guard !isRunning else { return }
        isRunning = true
        lastEmbed = 0
        camera.start(deviceID: deviceID, onFrame: { [self] buffer, time in
            do {
                if embedder == nil {
                    guard let url = AppInfo.modelURL else { throw CocoaError(.fileNoSuchFile) }
                    embedder = try FaceEmbedder(modelURL: url)
                }
                guard let face = try detector.detect(in: buffer), face.widthInPixels >= Self.minFaceWidth else {
                    return onFrame(Frame(time: time, face: nil, vector: nil))
                }
                var vector: [Float]?
                if time - lastEmbed >= embedInterval, abs(face.yaw) < Self.maxYaw {
                    lastEmbed = time
                    vector = try embedder?.embed(buffer, points: face.points)
                }
                onFrame(Frame(time: time, face: face, vector: vector))
            } catch {
                onError(error)
            }
        }, onError: onError)
    }

    func stop() {
        guard isRunning else { return }
        camera.stop()
        isRunning = false
    }
}
