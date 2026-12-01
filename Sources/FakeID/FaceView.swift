import AVFoundation
import FakeIDCore
import SwiftUI

struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.connection?.automaticallyAdjustsVideoMirroring = false
        layer.connection?.isVideoMirrored = true
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

/// Guides through the poses, or shows live what the lock screen would decide.
@MainActor
final class FaceCapture: ObservableObject {
    enum Mode { case enroll, test }
    enum Pose: CaseIterable {
        case front, left, right, up, down
        var text: String {
            switch self {
            case .front: L("pose.front")
            case .left: L("pose.left")
            case .right: L("pose.right")
            case .up: L("pose.up")
            case .down: L("pose.down")
            }
        }
    }

    static let perPose = 4
    static let consistency: Float = 0.4

    let scanner = Scanner()
    let mode: Mode
    @Published var message = L("capture.starting")
    @Published var progress = 0.0
    @Published var finished = false
    @Published var failed = false

    private let model: AppModel
    private var vectors: [[Float]] = []
    private var poseIndex = 0
    private var inPose = 0
    private var lastTaken: TimeInterval = 0
    private var frontYaw = 0.0, frontPitch = 0.0
    private var yawSide = 0.0, pitchSide = 0.0
    private var session: UnlockSession
    private var face: Enrollment?

    init(mode: Mode, model: AppModel) {
        self.mode = mode
        self.model = model
        session = UnlockSession(threshold: model.threshold, requiresBlink: true)
    }

    func start() {
        if mode == .test {
            face = try? model.loadFace(interactive: true)
            guard face != nil else { failed = true; message = L("capture.noFace"); return }
        }
        scanner.start(deviceID: model.cameraID, onFrame: { [weak self] frame in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.handle(frame) } }
        }, onError: { [weak self] error in
            log.error("capture: \(error.localizedDescription)")
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.failed = true; self?.message = L("capture.cameraError") }
            }
        })
    }

    func stop() { scanner.stop() }

    private func handle(_ frame: Scanner.Frame) {
        guard !finished, !failed else { return }
        mode == .enroll ? enroll(frame) : test(frame)
    }

    private func test(_ frame: Scanner.Frame) {
        guard let f = frame.face, let face else {
            _ = session.feedNoFace()
            message = L("capture.searching")
            return
        }
        let s = frame.vector.map(face.similarity)
        let verdict = session.feed(FrameInput(time: frame.time, box: f.box, openness: f.eyeOpenness,
                                              proportion: f.points.proportion, similarity: s))
        if let s { progress = Double(max(0, min(1, s / 0.8))) }
        switch verdict {
        case .accepted: finished = true; message = L("capture.recognised")
        case .rejected: failed = true; message = L("capture.rejected")
        case .waitingForBlink: message = L("capture.blink")
        case .searching: if let s { message = L("capture.similarity", Double(s)) }
        }
    }

    private func enroll(_ frame: Scanner.Frame) {
        let pose = Pose.allCases[poseIndex]
        guard let f = frame.face else { message = L("capture.searching"); return }
        guard f.faceCount == 1 else { message = L("capture.oneFace"); return }
        message = pose.text
        guard let v = frame.vector, frame.time - lastTaken > 0.2, fits(f, pose) else { return }
        if let first = vectors.first, Embedding.similarity(first, v) < Self.consistency { return }
        vectors.append(v)
        lastTaken = frame.time
        inPose += 1
        if inPose == Self.perPose {
            if pose == .front { frontYaw = f.yaw; frontPitch = f.pitch }
            if pose == .left { yawSide = f.yaw - frontYaw }
            if pose == .up { pitchSide = f.pitch - frontPitch }
            inPose = 0
            poseIndex += 1
        }
        progress = Double(vectors.count) / Double(Pose.allCases.count * Self.perPose)
        guard poseIndex == Pose.allCases.count else { return }
        scanner.stop()
        do {
            guard Enrollment.isConsistent(vectors, threshold: Self.consistency) else { throw CocoaError(.coderInvalidValue) }
            try model.saveFace(vectors)
            finished = true
            message = L("capture.saved")
        } catch {
            failed = true
            message = L("capture.saveError")
        }
    }

    /// Which way is "left" depends on camera mirroring, so the first side is
    /// free and the second one has to be the opposite.
    private func fits(_ f: FaceObservation, _ pose: Pose) -> Bool {
        let yaw = f.yaw - frontYaw, pitch = f.pitch - frontPitch
        switch pose {
        case .front: return abs(f.yaw) < 0.2
        case .left: return abs(yaw) > 0.2
        case .right: return abs(yaw) > 0.2 && yaw * yawSide < 0
        case .up: return abs(pitch) > 0.1 && abs(yaw) < 0.3
        case .down: return abs(pitch) > 0.1 && pitch * pitchSide < 0 && abs(yaw) < 0.3
        }
    }
}

struct FaceCaptureView: View {
    @StateObject private var capture: FaceCapture
    @Environment(\.dismiss) private var dismiss

    init(mode: FaceCapture.Mode, model: AppModel) {
        _capture = StateObject(wrappedValue: FaceCapture(mode: mode, model: model))
    }

    var body: some View {
        VStack(spacing: 16) {
            CameraPreview(session: capture.scanner.camera.session)
                .frame(width: 300, height: 300)
                .background(.black)
                .clipShape(Circle())
                .overlay(Circle().trim(to: capture.progress).stroke(capture.failed ? Color.red : .green, lineWidth: 6)
                    .rotationEffect(.degrees(-90)))
            Text(capture.message).font(.title3).multilineTextAlignment(.center).frame(height: 56)
            Button(L(capture.finished || capture.failed ? "done" : "cancel")) { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(24)
        .frame(width: 400)
        .onAppear { capture.start() }
        .onDisappear { capture.stop() }
    }
}
