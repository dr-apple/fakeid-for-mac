import AppKit
import FakeIDCore

/// Runs the scan while, and only while, the lock screen is showing.
@MainActor
final class UnlockController {
    private let model: AppModel
    private let scanner = Scanner()
    private var gate = ScanGate()
    private var timer: Timer?
    private var scanDeadline: TimeInterval = 0
    private var generation = 0
    private var typing = false
    private var awaitingResult = false
    private var check: FaceCheck?

    init(model: AppModel) {
        self.model = model
        let d = DistributedNotificationCenter.default()
        d.addObserver(self, selector: #selector(didLock), name: .init("com.apple.screenIsLocked"), object: nil,
                      suspensionBehavior: .deliverImmediately)
        d.addObserver(self, selector: #selector(didUnlock), name: .init("com.apple.screenIsUnlocked"), object: nil,
                      suspensionBehavior: .deliverImmediately)
        let w = NSWorkspace.shared.notificationCenter
        w.addObserver(self, selector: #selector(didSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        w.addObserver(self, selector: #selector(didSleep), name: NSWorkspace.willSleepNotification, object: nil)
        w.addObserver(self, selector: #selector(didWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        w.addObserver(self, selector: #selector(didSleep), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        w.addObserver(self, selector: #selector(didWake), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        if Screen.isLocked { didLock() }
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    @objc private func didLock() {
        stopScan()
        awaitingResult = false
        gate.locked(at: now)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    @objc private func didUnlock() {
        stopScan()
        LockOverlay.shared.hide()
        timer?.invalidate()
        timer = nil
        gate.unlocked()
        if awaitingResult {
            awaitingResult = false
            model.policy.unlockedByFace()
        } else {
            model.policy.unlockedManually()
        }
        model.refresh()
        model.probeKeychain()
    }

    @objc private func didSleep() { gate.displaySlept(); stopScan(); LockOverlay.shared.hide() }
    @objc private func didWake() { gate.displayWoke() }

    private func tick() {
        guard Screen.isLocked, !Screen.isDisplayAsleep else { return stopScan() }
        if scanner.isRunning {
            if now > scanDeadline {
                stopScan()
                LockOverlay.shared.show(.timeout, linger: 4)
            }
            return
        }
        guard !typing, !awaitingResult, model.enabled, model.status != .incomplete else { return }
        guard gate.shouldStart(now: now, lastInput: now - Screen.secondsSinceInput) else { return }
        // Say why nothing happens instead of staying silent.
        if model.status == .ready { startScan() } else { LockOverlay.shared.show(.off(model.status.text), linger: 5) }
    }

    private func startScan() {
        let face: Enrollment
        do {
            guard let e = try model.loadFace(interactive: false) else { return }
            face = e
        } catch {
            log.error("face data not readable")
            return
        }
        generation += 1
        let run = generation
        scanDeadline = now + AttemptPolicy.scanTimeout
        LockOverlay.shared.show(.look)
        // The network is looked up per scan, never cached from before locking.
        let check = FaceCheck(scanner: scanner, face: face, threshold: model.threshold,
                              liveness: !model.currentNetworkTrusted, flash: model.lightCheck) { [weak self] step in
            guard let self, self.generation == run else { return }
            let m: LockOverlay.Message
            switch step {
            case .searching: m = .look
            case .blink: m = .blink
            case .light: m = .light
            case .accepted, .rejected, .noLight: return self.finish(step, run: run)
            }
            if LockOverlay.shared.message != m { LockOverlay.shared.show(m) }
        }
        self.check = check
        check.start(deviceID: model.cameraID) { [weak self] error in
            log.error("scan: \(error.localizedDescription)")
            if self?.generation == run { self?.stopScan() }
        }
    }

    private func finish(_ step: FaceCheck.Step, run: Int) {
        guard run == generation else { return }
        stopScan()
        if step != .accepted {
            model.policy.scanRejected()
            LockOverlay.shared.show(step == .noLight ? .noLight : .rejected, linger: 4)
            return
        }
        LockOverlay.shared.show(.unlocking, linger: 6)
        typing = true
        Task { await unlock(); typing = false; gate.scanEnded(at: now) }
    }

    private func unlock() async {
        // Never mix with someone typing. Give up if they do not stop.
        for _ in 0..<20 where Screen.secondsSinceKey < 0.8 { try? await Task.sleep(for: .milliseconds(200)) }
        guard Screen.secondsSinceKey >= 0.8, Screen.isLocked, !Screen.isDisplayAsleep, model.policy.mayUnlock,
              let data = try? Keychain.read(.password, interactive: false),
              let password = String(data: data, encoding: .utf8) else { return }
        awaitingResult = true
        let outcome = await Task.detached { PasswordTyper.type(password) }.value
        guard outcome == .typed else { awaitingResult = false; return }
        try? await Task.sleep(for: .seconds(5))
        if awaitingResult {
            awaitingResult = false
            // Still locked although the display is on: the password was wrong.
            if Screen.isLocked { model.policy.passwordFailed() } else { model.policy.unlockedByFace() }
        }
    }

    private func stopScan() {
        let running = scanner.isRunning || check != nil
        check?.stop()
        check = nil
        guard running else { return }
        generation += 1
        scanner.stop()
        gate.scanEnded(at: now)
    }
}
