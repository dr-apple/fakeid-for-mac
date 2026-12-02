import AppKit
import FakeIDCore

/// Recognition, blink and light check, shared by the lock screen, password
/// dialogs and the Test page. Main thread only.
///
/// A blink alone is beaten by a video of the user blinking. So after the
/// blink the screen flashes red and blue in a random order; a real face
/// picks up that light, a phone screen hardly does, and no recording can
/// know the order. Afterwards the face must be recognised once more, so it
/// cannot be swapped during the flashes.
@MainActor
final class FaceCheck {
    enum Step: Equatable {
        case searching(Float?), blink, light, accepted, rejected, noLight
    }

    let scanner: Scanner
    private let face: Enrollment
    private let threshold: Float
    private let liveness: Bool
    private let flash: Bool
    private let onStep: (Step) -> Void
    private var session: UnlockSession

    private enum Phase { case scan, flashing, confirming(until: TimeInterval), done }
    private var phase = Phase.scan
    private var challenge: FlashChallenge?
    private var flashTask: Task<Void, Never>?
    /// Pictures taken under coloured light are not compared with the face.
    private var tinted: ClosedRange<TimeInterval>?
    private var flashBegin: TimeInterval?
    private var failedFlashes = 0
    private var generation = 0
    private var lastStep: Step?
    /// The latest light check, for the log and the Test page.
    private(set) var lastResult: FlashChallenge.Result?
    static let attempts = 2

    /// `liveness` false skips blink and light (trusted networks).
    init(scanner: Scanner, face: Enrollment, threshold: Float, liveness: Bool, flash: Bool,
         onStep: @escaping (Step) -> Void) {
        self.scanner = scanner
        self.face = face
        self.threshold = threshold
        self.liveness = liveness
        self.flash = flash
        self.onStep = onStep
        session = UnlockSession(threshold: threshold, requiresBlink: liveness)
    }

    func start(deviceID: String?, onError: @escaping (Error) -> Void) {
        generation += 1
        let run = generation
        scanner.start(deviceID: deviceID, onFrame: { [weak self] frame in
            DispatchQueue.main.async { MainActor.assumeIsolated { if self?.generation == run { self?.handle(frame) } } }
        }, onError: { [weak self] error in
            DispatchQueue.main.async { MainActor.assumeIsolated { if self?.generation == run { onError(error) } } }
        })
    }

    func stop() {
        generation += 1
        phase = .done
        endFlash()
        scanner.stop()
    }

    private func report(_ s: Step) {
        guard s != lastStep else { return }
        lastStep = s
        onStep(s)
    }

    private func finish(_ s: Step) {
        stop()
        report(s)
    }

    private func handle(_ frame: Scanner.Pipeline.Output) {
        if case .done = phase { return }
        var similarity = frame.sample.map { face.similarity(to: $0.vector) }
        if let t = frame.sample?.time, tinted?.contains(t) == true { similarity = nil }

        guard let f = frame.face else {
            // Coloured light may hide the face for a frame. A longer gap
            // still restarts, because the session checks the time between faces.
            if case .flashing = phase { return }
            _ = session.feedNoFace()
            return restart()
        }
        if case .flashing = phase, let colour = f.colour { challenge?.feed(time: frame.time, colour: colour) }
        let verdict = session.feed(FrameInput(time: frame.time, box: f.box, openness: f.eyeOpenness,
                                              proportion: f.points.proportion, similarity: similarity,
                                              sampleTime: frame.sample?.time))
        switch phase {
        case .done: return
        case .scan:
            switch verdict {
            case .searching: report(.searching(similarity))
            case .waitingForBlink: report(.blink)
            case .rejected: finish(.rejected)
            case .accepted: liveness && flash ? beginFlash() : finish(.accepted)
            }
        case .flashing:
            // Lost track of the face: it may have been swapped.
            if verdict == .searching || verdict == .rejected { restart() }
        case .confirming(let until):
            if verdict == .searching || verdict == .rejected { return restart() }
            if let s = similarity, let t = frame.sample?.time, let end = tinted?.upperBound, t > end {
                return s >= threshold ? finish(.accepted) : restart()
            }
            if frame.time > until { restart() }
        }
    }

    /// Back to the start, blink included.
    private func restart() {
        switch phase {
        case .flashing, .confirming:
            endFlash()
            session = UnlockSession(threshold: threshold, requiresBlink: liveness)
            phase = .scan
        case .scan:
            break
        case .done:
            return
        }
        report(.searching(nil))
    }

    private func beginFlash() {
        phase = .flashing
        report(.light)
        let c = FlashChallenge.random()
        challenge = c
        let begin = HostClock.now
        flashBegin = begin
        tinted = begin...begin + 60
        let run = generation
        flashTask = Task { @MainActor [weak self] in
            for colour in c.colours {
                guard let self, self.generation == run, case .flashing = self.phase else { return }
                ScreenFlash.shared.show(colour)
                self.challenge?.shown(at: HostClock.now)
                try? await Task.sleep(for: .seconds(FlashChallenge.segment))
            }
            guard let self, self.generation == run, case .flashing = self.phase else { return }
            self.challenge?.finished(at: HostClock.now)
            self.lightOff()
            // Frames from the last flashes are still on their way.
            try? await Task.sleep(for: .milliseconds(400))
            guard self.generation == run, case .flashing = self.phase, let done = self.challenge else { return }
            self.judge(done.evaluate())
        }
    }

    private func judge(_ result: FlashChallenge.Result) {
        lastResult = result
        log.notice("light check: \(result.description, privacy: .public)")
        challenge = nil
        if result.passed {
            phase = .confirming(until: HostClock.now + 2.5)
            return
        }
        failedFlashes += 1
        if failedFlashes >= Self.attempts { return finish(.noLight) }
        // One more try with a new order; the face is still being tracked.
        phase = .scan
        session = UnlockSession(threshold: threshold, requiresBlink: false)
        report(.searching(nil))
    }

    private func endFlash() {
        flashTask?.cancel()
        flashTask = nil
        challenge = nil
        lightOff()
    }

    private func lightOff() {
        ScreenFlash.shared.hide()
        // Coloured light still reaches pictures taken just after.
        if let b = flashBegin { tinted = b...HostClock.now + 0.15 }
        flashBegin = nil
    }
}
