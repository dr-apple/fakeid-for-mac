import CoreGraphics
import CoreVideo
import Foundation

/// Mean colour (0...1 per channel) of the middle of the face and of the
/// upper corners of the picture, which usually show the room behind.
public struct FrameColour: Equatable {
    public var face: SIMD3<Float>
    public var surround: SIMD3<Float>?

    public init(face: SIMD3<Float>, surround: SIMD3<Float>?) {
        self.face = face
        self.surround = surround
    }

    /// How much redder than blue, independent of brightness and exposure.
    static func tint(_ c: SIMD3<Float>) -> Float? {
        let sum = c.x + c.y + c.z
        return sum > 0.03 ? (c.x - c.z) / sum : nil
    }
}

public enum ColourMeter {
    /// `box` normalised, origin bottom left, as Vision reports it.
    public static func measure(_ buffer: CVPixelBuffer, box: CGRect) -> FrameColour? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)

        func mean(xs: Range<Int>, ys: Range<Int>, skip: CGRect?) -> SIMD3<Float>? {
            var sum = SIMD3<Float>(repeating: 0)
            var n = 0
            for y in Swift.stride(from: ys.lowerBound, to: ys.upperBound, by: 4) {
                let row = base + y * stride
                for x in Swift.stride(from: xs.lowerBound, to: xs.upperBound, by: 4) {
                    if let skip, skip.contains(CGPoint(x: x, y: y)) { continue }
                    let p = row + x * 4
                    sum += SIMD3(Float(p[2]), Float(p[1]), Float(p[0]))
                    n += 1
                }
            }
            return n >= 40 ? sum / Float(n) / 255 : nil
        }
        func clamp(_ v: CGFloat, _ limit: Int) -> Int { max(0, min(limit, Int(v))) }

        // Pixel rows run top down; Vision's y runs bottom up.
        let W = CGFloat(w), H = CGFloat(h)
        let faceXs = clamp((box.minX + box.width * 0.25) * W, w)..<clamp((box.minX + box.width * 0.75) * W, w)
        let faceYs = clamp((1 - box.minY - box.height * 0.7) * H, h)..<clamp((1 - box.minY - box.height * 0.2) * H, h)
        guard !faceXs.isEmpty, !faceYs.isEmpty, let face = mean(xs: faceXs, ys: faceYs, skip: nil) else { return nil }

        let around = CGRect(x: box.minX * W, y: (1 - box.maxY) * H, width: box.width * W, height: box.height * H)
            .insetBy(dx: -box.width * W * 0.2, dy: -box.height * H * 0.2)
        let top = 0..<Int(H * 0.25)
        let left = mean(xs: 0..<Int(W * 0.2), ys: top, skip: around)
        let right = mean(xs: Int(W * 0.8)..<w, ys: top, skip: around)
        let surround: SIMD3<Float>? = switch (left, right) {
        case let (l?, r?): (l + r) / 2
        case let (l?, nil): l
        case let (nil, r?): r
        default: nil
        }
        return FrameColour(face: face, surround: surround)
    }
}

/// The screen turns red and blue in a random order while the camera watches.
///
/// A face in front of the screen picks up the colour. A phone held up to the
/// camera shines with its own light and barely does, and a prepared video
/// cannot know the order in advance.
public struct FlashChallenge {
    public enum Colour: Int, CaseIterable {
        case red, blue
        var sign: Float { self == .red ? 1 : -1 }
    }

    public static let segment: TimeInterval = 0.25

    public let colours: [Colour]
    public private(set) var starts: [TimeInterval] = []
    public private(set) var end: TimeInterval?
    private var frames: [(time: TimeInterval, colour: FrameColour)] = []

    public init(colours: [Colour]) {
        self.colours = colours
    }

    /// Half red, half blue, never in an order that looks like a slow drift.
    public static func random<G: RandomNumberGenerator>(count: Int = 8, using rng: inout G) -> FlashChallenge {
        let half = [Colour](repeating: .red, count: count / 2) + [Colour](repeating: .blue, count: count - count / 2)
        while true {
            let c = half.shuffled(using: &rng)
            let trend = pearson(c.indices.map { Float($0) }, c.map(\.sign)) ?? 0
            let runs = zip(c, c.dropFirst()).filter { $0 != $1 }.count
            if abs(trend) < 0.3, runs >= count / 3 { return FlashChallenge(colours: c) }
        }
    }

    public static func random(count: Int = 8) -> FlashChallenge {
        var g = SystemRandomNumberGenerator()
        return random(count: count, using: &g)
    }

    /// The next colour went on screen now.
    public mutating func shown(at time: TimeInterval) {
        if starts.count < colours.count { starts.append(time) }
    }

    public mutating func finished(at time: TimeInterval) { end = time }

    public mutating func feed(time: TimeInterval, colour: FrameColour) {
        frames.append((time, colour))
    }

    public struct Result: Equatable, CustomStringConvertible {
        /// Face tint under red minus face tint under blue.
        public var response: Float
        /// The same for the upper corners of the picture.
        public var surround: Float?
        public var correlation: Float
        public var lag: TimeInterval
        public var frames: Int
        public var passed: Bool

        public static let minResponse: Float = 0.03
        public static let minCorrelation: Float = 0.6
        /// The room behind is far from the screen and changes much less.
        public static let maxSurroundShare: Float = 0.6

        public static let none = Result(response: 0, surround: nil, correlation: 0, lag: 0, frames: 0, passed: false)

        public var description: String {
            let s = surround.map { String(format: "%.3f", $0) } ?? "-"
            return String(format: "response %.3f, correlation %.2f, surround %@, lag %.0f ms, %d frames, %@",
                          response, correlation, s, lag * 1000, frames, passed ? "passed" : "failed")
        }
    }

    public func evaluate() -> Result {
        guard starts.count == colours.count, let end else { return .none }
        // Exposure and auto white balance drift slowly; take that out first.
        let faceTint = detrended(frames.map { ($0.time, FrameColour.tint($0.colour.face)) })
        let surroundTint = detrended(frames.map { ($0.time, $0.colour.surround.flatMap(FrameColour.tint)) })

        var best: (lag: TimeInterval, correlation: Float, response: Float, count: Int)?
        // The camera sees a colour some time after it was asked for.
        for lag in Swift.stride(from: 0.0, through: 0.3, by: 0.02) {
            guard let m = measure(faceTint, lag: lag, end: end) else { continue }
            if best == nil || m.correlation > best!.correlation { best = (lag, m.correlation, m.response, m.count) }
        }
        guard let best else { return .none }
        let surround = measure(surroundTint, lag: best.lag, end: end)?.response
        let passed = best.correlation >= Result.minCorrelation && best.response >= Result.minResponse
            && (surround ?? 0) <= best.response * Result.maxSurroundShare
        return Result(response: best.response, surround: surround, correlation: best.correlation, lag: best.lag,
                      frames: best.count, passed: passed)
    }

    private func measure(_ values: [(TimeInterval, Float?)], lag: TimeInterval, end: TimeInterval)
        -> (correlation: Float, response: Float, count: Int)? {
        var signs: [Float] = [], tints: [Float] = []
        var segments: [Colour: Set<Int>] = [:]
        for (time, tint) in values {
            guard let tint else { continue }
            let t = time - lag
            guard let k = starts.lastIndex(where: { $0 <= t }) else { continue }
            let stop = k + 1 < starts.count ? starts[k + 1] : end
            // Skip pictures exposed while the colour changed.
            guard t - starts[k] >= 0.05, stop - t >= 0.02 else { continue }
            signs.append(colours[k].sign)
            tints.append(tint)
            segments[colours[k], default: []].insert(k)
        }
        guard (segments[.red]?.count ?? 0) >= 2, (segments[.blue]?.count ?? 0) >= 2,
              let r = Self.pearson(signs, tints) else { return nil }
        func mean(_ sign: Float) -> Float {
            let v = zip(signs, tints).filter { $0.0 == sign }.map(\.1)
            return v.reduce(0, +) / Float(v.count)
        }
        return (r, mean(1) - mean(-1), tints.count)
    }

    private func detrended(_ values: [(TimeInterval, Float?)]) -> [(TimeInterval, Float?)] {
        let known = values.compactMap { v in v.1.map { (v.0, Double($0)) } }
        guard known.count >= 3 else { return values }
        let mt = known.map(\.0).reduce(0, +) / Double(known.count)
        let mv = known.map(\.1).reduce(0, +) / Double(known.count)
        let cov = known.reduce(0) { $0 + ($1.0 - mt) * ($1.1 - mv) }
        let varT = known.reduce(0) { $0 + ($1.0 - mt) * ($1.0 - mt) }
        let slope = varT > 0 ? cov / varT : 0
        return values.map { time, value in (time, value.map { $0 - Float(slope * (time - mt)) }) }
    }

    static func pearson(_ a: [Float], _ b: [Float]) -> Float? {
        guard a.count == b.count, a.count >= 4 else { return nil }
        let n = Float(a.count)
        let ma = a.reduce(0, +) / n, mb = b.reduce(0, +) / n
        var ab: Float = 0, aa: Float = 0, bb: Float = 0
        for (x, y) in zip(a, b) {
            ab += (x - ma) * (y - mb)
            aa += (x - ma) * (x - ma)
            bb += (y - mb) * (y - mb)
        }
        guard aa > 0, bb > 0 else { return nil }
        return ab / (aa * bb).squareRoot()
    }
}
