import Foundation

/// Walks through the enrolment poses. Only "front" is mandatory; the others
/// are skipped if they cannot be reached, so that enrolment never hangs.
public struct PoseGuide {
    public enum Pose: CaseIterable { case front, left, right, up, down }
    public enum Hint: Equatable { case hold, further, tooFar, unclear }

    public static let perPose = 4
    public static let timeout: TimeInterval = 12
    public static let maxYaw = 0.65
    static let consistency: Float = 0.4

    public private(set) var vectors: [[Float]] = []
    private var index = 0
    private var inPose = 0
    private var poseStart: TimeInterval?
    private var lastTaken = -Double.infinity
    private var frontYaws: [Double] = [], frontPitches: [Double] = []
    private var yawSide = 0.0, pitchSide = 0.0

    public init() {}

    public var pose: Pose? { index < Pose.allCases.count ? Pose.allCases[index] : nil }
    public var progress: Double {
        (Double(index) + Double(inPose) / Double(Self.perPose)) / Double(Pose.allCases.count)
    }

    /// `vector` is nil for frames that were not embedded.
    public mutating func feed(time: TimeInterval, yaw: Double, pitch: Double, vector: [Float]?) -> Hint {
        guard let pose else { return .hold }
        let start = poseStart ?? time
        poseStart = start
        if pose != .front, time - start > Self.timeout { next(); return .hold }
        if abs(yaw) >= Self.maxYaw { return .tooFar }
        guard fits(pose, yaw, pitch) else { return .further }
        guard let vector, time - lastTaken >= 0.2 else { return .hold }
        // Compared with every vector so far: a turned head resembles the
        // previous pose more than the first frame.
        if !vectors.isEmpty, (vectors.map { Embedding.similarity($0, vector) }.max() ?? -1) < Self.consistency {
            return .unclear
        }
        vectors.append(vector)
        lastTaken = time
        inPose += 1
        switch pose {
        case .front: frontYaws.append(yaw); frontPitches.append(pitch)
        case .left, .right: if yawSide == 0 { yawSide = yaw - frontYaw }
        case .up, .down: if pitchSide == 0 { pitchSide = pitch - frontPitch }
        }
        if inPose == Self.perPose { next() }
        return .hold
    }

    private mutating func next() {
        index += 1
        inPose = 0
        poseStart = nil
    }

    private var frontYaw: Double { frontYaws.isEmpty ? 0 : frontYaws.sorted()[frontYaws.count / 2] }
    private var frontPitch: Double { frontPitches.isEmpty ? 0 : frontPitches.sorted()[frontPitches.count / 2] }

    /// Which way is "left" depends on mirroring, so the first side is free and
    /// the second one has to be the opposite.
    private func fits(_ pose: Pose, _ yaw: Double, _ pitch: Double) -> Bool {
        let y = yaw - frontYaw, p = pitch - frontPitch
        switch pose {
        case .front: return abs(yaw) < 0.2
        case .left: return abs(y) > 0.18
        case .right: return abs(y) > 0.18 && y * yawSide <= 0
        case .up: return abs(p) > 0.09 && abs(y) < 0.3
        case .down: return abs(p) > 0.09 && abs(y) < 0.3 && p * pitchSide <= 0
        }
    }
}
