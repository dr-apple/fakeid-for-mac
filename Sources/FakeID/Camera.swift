import AVFoundation

/// Delivers BGRA frames on a private queue. The camera is only open between
/// start() and stop().
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum Failure: Error { case noDevice, notAllowed, configuration }

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "fakeid.camera", qos: .userInitiated)
    private var onFrame: ((CVPixelBuffer, TimeInterval) -> Void)?
    private let output = AVCaptureVideoDataOutput()

    static var devices: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
                                         mediaType: .video, position: .unspecified).devices
    }

    static func preferred(id: String?) -> AVCaptureDevice? {
        devices.first { $0.uniqueID == id }
            ?? devices.first { $0.deviceType == .builtInWideAngleCamera }
            ?? devices.first { $0.deviceType == .external }
    }

    func start(deviceID: String?, onFrame: @escaping (CVPixelBuffer, TimeInterval) -> Void,
               onError: @escaping (Error) -> Void) {
        queue.async { [self] in
            do {
                guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { throw Failure.notAllowed }
                guard let device = Self.preferred(id: deviceID) else { throw Failure.noDevice }
                try configure(device)
                self.onFrame = onFrame
                session.startRunning()
            } catch {
                onError(error)
            }
        }
    }

    /// Returns only once no further frame can arrive.
    func stop() {
        queue.sync {
            onFrame = nil
            if session.isRunning { session.stopRunning() }
        }
    }

    private func configure(_ device: AVCaptureDevice) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach(session.removeInput)
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw Failure.configuration }
        session.addInput(input)
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        if !session.outputs.contains(output) {
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddOutput(output) else { throw Failure.configuration }
            session.addOutput(output)
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        onFrame?(buffer, CMSampleBufferGetPresentationTimeStamp(sample).seconds)
    }
}
