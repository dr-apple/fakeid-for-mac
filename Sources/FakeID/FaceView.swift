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
    let scanner = Scanner()
    let mode: Mode
    @Published var message = L("capture.starting")
    @Published var progress = 0.0
    @Published var finished = false
    @Published var failed = false
    /// Measured values of the light check, to see how much margin there is.
    @Published var detail: String?

    private var saving = false
    private let model: AppModel
    private var guide = PoseGuide()
    private var check: FaceCheck?

    init(mode: Mode, model: AppModel) {
        self.mode = mode
        self.model = model
    }

    func start() {
        if mode == .test { return startTest() }
        scanner.start(deviceID: model.cameraID, onFrame: { [weak self] frame in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.handle(frame) } }
        }, onError: { [weak self] error in
            log.error("capture: \(error.localizedDescription)")
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.failed = true; self?.message = L("capture.cameraError") }
            }
        })
    }

    func stop() {
        check?.stop()
        scanner.stop()
    }

    private func handle(_ frame: Scanner.Pipeline.Output) {
        guard !finished, !failed, !saving else { return }
        enroll(frame)
    }

    /// Exactly what the lock screen does, trusted networks aside.
    private func startTest() {
        guard let face = try? model.loadFace(interactive: true) else {
            failed = true
            message = L("capture.noFace")
            return
        }
        let check = FaceCheck(scanner: scanner, face: face, threshold: model.threshold, liveness: true,
                              flash: model.lightCheck) { [weak self] step in self?.show(step) }
        self.check = check
        check.start(deviceID: model.cameraID) { [weak self] error in
            log.error("capture: \(error.localizedDescription)")
            self?.failed = true
            self?.message = L("capture.cameraError")
        }
    }

    private func show(_ step: FaceCheck.Step) {
        if let r = check?.lastResult {
            detail = L("capture.lightValues", Double(r.response), Double(FlashChallenge.Result.minResponse),
                       Double(r.correlation), Double(r.surround ?? 0))
        }
        switch step {
        case .searching(let s):
            if let s { progress = Double(max(0, min(1, s / 0.8))); message = L("capture.similarity", Double(s)) }
            else { message = L("capture.searching") }
        case .blink: message = L("capture.blink")
        case .light: message = L("capture.light")
        case .accepted: finished = true; progress = 1; message = L("capture.recognised")
        case .rejected: failed = true; message = L("capture.rejected")
        case .noLight: failed = true; message = L("capture.noLight")
        }
    }

    private func enroll(_ frame: Scanner.Pipeline.Output) {
        guard let f = frame.face else { message = L("capture.searching"); return }
        guard f.faceCount == 1 else { message = L("capture.oneFace"); return }
        // The pose has to be that of the picture the vector was made from.
        let hint = guide.feed(time: frame.time, yaw: f.yaw, pitch: f.pitch,
                              sample: frame.sample.map { .init(time: $0.time, yaw: $0.face.yaw, pitch: $0.face.pitch,
                                                               vector: $0.vector) })
        progress = guide.progress
        if let pose = guide.pose {
            message = switch hint {
            case .hold, .further: pose.text
            case .tooFar: L("capture.tooFar")
            case .unclear(let similarity): L("capture.unclear", Double(similarity))
            }
            return
        }
        scanner.stop()
        saving = true
        message = L("capture.saving")
        Task {
            do {
                try await model.saveFace(guide.vectors)
                finished = true
                message = L("capture.saved")
            } catch {
                log.error("save face: \(error.localizedDescription)")
                failed = true
                message = L("capture.saveError")
            }
            saving = false
        }
    }
}

private extension PoseGuide.Pose {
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
            if let detail = capture.detail {
                Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Button(L(capture.finished || capture.failed ? "done" : "cancel")) { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(24)
        .frame(width: 400)
        .onAppear { capture.start() }
        .onDisappear { capture.stop() }
    }
}
