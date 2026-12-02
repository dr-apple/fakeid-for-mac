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

    private var saving = false
    private let model: AppModel
    private var guide = PoseGuide()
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

    private func handle(_ frame: Scanner.Pipeline.Output) {
        guard !finished, !failed, !saving else { return }
        mode == .enroll ? enroll(frame) : test(frame)
    }

    private func test(_ frame: Scanner.Pipeline.Output) {
        guard let f = frame.face, let face else {
            _ = session.feedNoFace()
            message = L("capture.searching")
            return
        }
        let s = frame.sample.map { face.similarity(to: $0.vector) }
        let verdict = session.feed(FrameInput(time: frame.time, box: f.box, openness: f.eyeOpenness,
                                              proportion: f.points.proportion, similarity: s,
                                              sampleTime: frame.sample?.time))
        if let s { progress = Double(max(0, min(1, s / 0.8))) }
        switch verdict {
        case .accepted: finished = true; scanner.stop(); message = L("capture.recognised")
        case .rejected: failed = true; scanner.stop(); message = L("capture.rejected")
        case .waitingForBlink: message = L("capture.blink")
        case .searching: if let s { message = L("capture.similarity", Double(s)) }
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
            Button(L(capture.finished || capture.failed ? "done" : "cancel")) { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(24)
        .frame(width: 400)
        .onAppear { capture.start() }
        .onDisappear { capture.stop() }
    }
}
