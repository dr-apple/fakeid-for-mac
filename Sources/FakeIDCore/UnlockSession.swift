import CoreGraphics
import Foundation

public struct FrameInput {
    public var time: TimeInterval
    public var box: CGRect
    public var openness: Double
    public var proportion: Double
    /// nil if no comparison has finished since the last frame.
    public var similarity: Float?
    /// When the compared picture was taken; may be earlier than `time`.
    public var sampleTime: TimeInterval

    public init(time: TimeInterval, box: CGRect, openness: Double, proportion: Double, similarity: Float?,
                sampleTime: TimeInterval? = nil) {
        self.time = time
        self.box = box
        self.openness = openness
        self.proportion = proportion
        self.similarity = similarity
        self.sampleTime = sampleTime ?? time
    }
}

/// Decides, frame by frame, whether the enrolled person is sitting there.
/// Pure logic, so it can be tested without a camera.
public struct UnlockSession {
    public enum Verdict: Equatable { case searching, waitingForBlink, accepted, rejected }

    public let threshold: Float
    public let requiresBlink: Bool
    public var matchesNeeded = 3
    public var missesUntilRejected = 25
    public var maxGap: TimeInterval = 0.7

    private var matches = 0
    private var misses = 0
    private var totalMisses = 0
    private var last: FrameInput?
    private var trackStart = -Double.infinity
    private var blink = BlinkDetector()
    private var blinkedAt: TimeInterval?

    public init(threshold: Float, requiresBlink: Bool) {
        self.threshold = threshold
        self.requiresBlink = requiresBlink
    }

    public mutating func feedNoFace() -> Verdict {
        restart()
        return .searching
    }

    public mutating func feed(_ f: FrameInput) -> Verdict {
        if let last, f.time - last.time > maxGap || jumped(last.box, f.box) { restart() }
        if last == nil { trackStart = f.time }
        last = f

        // A result from before this face was tracked says nothing about it.
        let similarity = f.sampleTime >= trackStart ? f.similarity : nil
        if let s = similarity {
            if s >= threshold {
                matches += 1
                misses = 0
            } else {
                misses += 1
                totalMisses += 1
                if totalMisses >= missesUntilRejected { return .rejected }
                // One bad frame (closed eyes, motion blur) is fine, two are not.
                if misses >= 2 { restart(); return .searching }
            }
        }
        if blink.feed(time: f.time, openness: f.openness, proportion: f.proportion), matches >= matchesNeeded {
            blinkedAt = f.time
        }
        guard matches >= matchesNeeded else { return .searching }
        if !requiresBlink { return .accepted }
        // The face must be confirmed once more after the blink.
        guard let b = blinkedAt, f.sampleTime >= b, let s = similarity, s >= threshold else { return .waitingForBlink }
        return .accepted
    }

    private mutating func restart() {
        matches = 0
        misses = 0
        blinkedAt = nil
        last = nil
        blink.reset()
    }

    /// A different face cannot slip in between two frames unnoticed.
    private func jumped(_ a: CGRect, _ b: CGRect) -> Bool {
        let i = a.intersection(b)
        guard !i.isNull else { return true }
        let overlap = i.width * i.height
        return overlap / (a.width * a.height + b.width * b.height - overlap) < 0.3
    }
}
