import Foundation

/// Detects open -> closed -> open within the time a real blink takes.
public struct BlinkDetector {
    public var closedRatio = 0.6
    public var reopenRatio = 0.8
    public var minOpenness = 0.15
    public var duration: ClosedRange<TimeInterval> = 0.03...0.7
    public var maxProportionDrift = 0.12

    private var baseline: [Double] = []
    private var closedAt: TimeInterval?
    private var proportionBefore = 0.0

    public init() {}

    public mutating func reset() { self = BlinkDetector() }

    /// Returns true on the frame in which the eyes have reopened.
    public mutating func feed(time: TimeInterval, openness: Double, proportion: Double) -> Bool {
        guard baseline.count >= 5 else {
            if openness >= minOpenness { baseline.append(openness); proportionBefore = proportion }
            return false
        }
        let open = baseline.sorted()[baseline.count / 2]

        if let start = closedAt {
            if time - start > duration.upperBound { reset(); return false }
            guard openness >= open * reopenRatio else { return false }
            closedAt = nil
            return time - start >= duration.lowerBound
                && abs(proportion - proportionBefore) <= maxProportionDrift * proportionBefore
        }
        if openness < open * closedRatio {
            closedAt = time
        } else if openness >= open * reopenRatio {
            baseline.append(openness)
            if baseline.count > 15 { baseline.removeFirst() }
            proportionBefore = proportion
        }
        return false
    }
}
