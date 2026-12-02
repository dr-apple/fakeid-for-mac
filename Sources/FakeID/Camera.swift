import AVFoundation

/// Delivers BGRA frames on a private queue. The camera is only open between
/// start() and stop().
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum Failure: Error { case noDevice, notAllowed, configuration }

    let session = AVCaptureSession()
    /// Starting and stopping must never wait behind frames, hence two queues.
    private let control = DispatchQueue(label: "fakeid.camera.control", qos: .userInitiated)
    private let frames = DispatchQueue(label: "fakeid.camera.frames", qos: .userInitiated)
    private let lock = NSLock()
    private var onFrame: ((CVPixelBuffer, TimeInterval) -> Void)?
    private var wanted = 0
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
        let run = lock.withLock { () -> Int in
            wanted += 1
            self.onFrame = onFrame
            return wanted
        }
        control.async { [self] in
            // Stopped again before it got here.
            guard lock.withLock({ wanted == run }) else { return }
            do {
                guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { throw Failure.notAllowed }
                guard let device = Self.preferred(id: deviceID) else { throw Failure.noDevice }
                try configure(device)
                session.startRunning()
            } catch {
                onError(error)
            }
        }
    }

    /// Frames end at once, the camera itself a moment later.
    func stop() {
        lock.withLock {
            wanted += 1
            onFrame = nil
        }
        control.async { [self] in if session.isRunning { session.stopRunning() } }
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
            output.setSampleBufferDelegate(self, queue: frames)
            guard session.canAddOutput(output) else { throw Failure.configuration }
            session.addOutput(output)
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        let handler = lock.withLock { onFrame }
        // On the host clock, the one the screen flashes are timed with.
        var time = CMSampleBufferGetPresentationTimeStamp(sample)
        if let clock = session.synchronizationClock { time = CMSyncConvertTime(time, from: clock, to: CMClockGetHostTimeClock()) }
        handler?(buffer, time.seconds)
    }
}

enum HostClock {
    static var now: TimeInterval { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
}
