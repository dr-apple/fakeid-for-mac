import AppKit
import Carbon
import FakeIDCore
import SwiftUI

/// Fills macOS password dialogs, but only when asked to.
///
/// Sitting in front of the Mac is not consent: malware can open a genuine
/// administrator dialog at any time. So nothing happens until the user presses
/// the shortcut or the button, and then a blink is always required.
@MainActor
final class PromptFiller: ObservableObject {
    static let shared = PromptFiller()
    static let shortcut = "⌃⌥⌘F"
    private static let timeout: TimeInterval = 20

    enum State: Equatable { case idle, offering, scanning, blink, done, failed(String) }
    @Published private(set) var state: State = .idle
    @Published private(set) var lastResult: String?

    private let model = AppModel.shared
    private let scanner = Scanner()
    private var tracker = PromptTracker()
    private var timer: Timer?
    private var panel: NSPanel?
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var generation = 0
    private var deadline: TimeInterval = 0
    private var target: pid_t?

    /// Follows the setting.
    func update() {
        let on = model.fillPrompts && model.enabled
        if on, timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            registerHotKey()
        } else if !on {
            timer?.invalidate()
            timer = nil
            if let hotKey { UnregisterEventHotKey(hotKey) }
            hotKey = nil
            cancel()
        }
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func tick() {
        // FakeID's own questions protect its settings and stay manual.
        guard !Screen.isLocked, !Account.isConfirming, model.status == .ready else {
            if state != .idle { cancel() }
            return
        }
        let offer = tracker.feed(owner: SystemPrompt.secureInputOwner, isSystemDialog: SystemPrompt.isGenuine)
        switch state {
        case .idle:
            if offer != nil { state = .offering; showPanel() }
        case .offering:
            if offer == nil { cancel() }
        case .scanning, .blink:
            if let target, !SystemPrompt.stillFocused(target) { cancel() }
            else if now > deadline { finish(.failed(L("prompt.timeout"))) }
        case .done, .failed:
            if tracker.offered == nil { cancel() }
        }
    }

    /// Shortcut or button: this is the user's consent.
    func fill() {
        tick()
        guard state == .offering else { return explain() }
        guard let pid = tracker.take(), SystemPrompt.stillFocused(pid) else { return explain() }
        let face: Enrollment
        do {
            guard let e = try model.loadFace(interactive: false) else { return finish(.failed(L("capture.noFace"))) }
            face = e
        } catch {
            return finish(.failed(L("status.keychainDenied")))
        }
        target = pid
        state = .scanning
        deadline = now + Self.timeout
        generation += 1
        let run = generation
        // Trusted networks do not count here.
        var session = UnlockSession(threshold: model.threshold, requiresBlink: true)
        var done = false // only touched by the pipeline's serial queue
        scanner.start(deviceID: model.cameraID, onFrame: { [weak self] frame in
            guard !done else { return }
            let verdict: UnlockSession.Verdict
            if let f = frame.face {
                verdict = session.feed(FrameInput(time: frame.time, box: f.box, openness: f.eyeOpenness,
                                                  proportion: f.points.proportion,
                                                  similarity: frame.sample.map { face.similarity(to: $0.vector) },
                                                  sampleTime: frame.sample?.time))
            } else {
                verdict = session.feedNoFace()
            }
            done = verdict == .accepted || verdict == .rejected
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.handle(verdict, run) } }
        }, onError: { [weak self] error in
            log.error("prompt scan: \(error.localizedDescription)")
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if self?.generation == run { self?.finish(.failed(L("capture.cameraError"))) }
                }
            }
        })
    }

    private func handle(_ verdict: UnlockSession.Verdict, _ run: Int) {
        guard run == generation, scanner.isRunning, let target else { return }
        switch verdict {
        case .searching: if state != .scanning { state = .scanning }
        case .waitingForBlink: if state != .blink { state = .blink }
        case .rejected:
            model.policy.scanRejected()
            finish(.failed(L("capture.rejected")))
        case .accepted:
            scanner.stop()
            generation += 1
            let press = model.pressReturn
            guard SystemPrompt.isGenuine(target), SystemPrompt.stillFocused(target),
                  let data = try? Keychain.read(.password, interactive: false),
                  let password = String(data: data, encoding: .utf8) else {
                return finish(.failed(L("prompt.gone")))
            }
            Task {
                let outcome = await Task.detached { PasswordTyper.fill(password, into: target, pressReturn: press) }.value
                finish(outcome == .typed ? .done : .failed(L("prompt.gone")))
            }
        }
    }

    private func finish(_ result: State) {
        generation += 1
        scanner.stop()
        state = result
        lastResult = text
        let run = generation
        Task {
            try? await Task.sleep(for: .seconds(2))
            if run == generation { cancel() }
        }
    }

    /// The shortcut never does nothing silently.
    private func explain() {
        guard state == .idle || state == .offering else { return }
        let reason: String
        if Screen.isLocked || Account.isConfirming {
            return
        } else if model.status != .ready {
            reason = model.status.text
        } else if let owner = SystemPrompt.secureInputOwner {
            reason = tracker.offered == owner ? L("prompt.used") : L("prompt.unsupported", SystemPrompt.name(of: owner))
        } else {
            reason = L("prompt.noField")
        }
        finish(.failed(reason))
        showPanel()
    }

    /// Shown on the Test page.
    var focusedField: String {
        guard let owner = SystemPrompt.secureInputOwner else { return L("prompt.noField") }
        let name = SystemPrompt.name(of: owner)
        return SystemPrompt.isGenuine(owner) ? L("prompt.supported", name) : L("prompt.unsupported", name)
    }

    func cancel() {
        generation += 1
        scanner.stop()
        target = nil
        state = .idle
        panel?.orderOut(nil)
    }

    var text: String {
        switch state {
        case .idle: ""
        case .offering: L("prompt.offer", Self.shortcut)
        case .scanning: L("prompt.look")
        case .blink: L("capture.blink")
        case .done: L("prompt.done")
        case .failed(let m): m
        }
    }

    // MARK: Panel and shortcut

    private func showPanel() {
        if panel == nil {
            // Must never take the keyboard away from the dialog.
            let p = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.level = .screenSaver
            p.isFloatingPanel = true
            p.becomesKeyOnlyIfNeeded = true
            p.hidesOnDeactivate = false
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let host = NSHostingView(rootView: PromptPanel(filler: self))
            host.frame = NSRect(x: 0, y: 0, width: 400, height: 56)
            p.contentView = host
            p.setContentSize(host.frame.size)
            panel = p
        }
        if let screen = NSScreen.main, let panel {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.maxY - panel.frame.height - 12))
            panel.orderFrontRegardless()
        }
    }

    private func registerHotKey() {
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { PromptFiller.shared.fill() } }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_F), UInt32(controlKey | optionKey | cmdKey),
                                         EventHotKeyID(signature: 0x464B4944, id: 1), GetApplicationEventTarget(), 0, &hotKey)
        if status != noErr { log.error("shortcut not available: \(status)") }
    }
}

private struct PromptPanel: View {
    @ObservedObject var filler: PromptFiller

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "face.smiling").font(.title2)
            Text(filler.text).lineLimit(2)
            Spacer(minLength: 0)
            if filler.state == .offering { Button(L("prompt.fill")) { filler.fill() } }
        }
        .padding(.horizontal, 16)
        .frame(width: 400, height: 56)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
