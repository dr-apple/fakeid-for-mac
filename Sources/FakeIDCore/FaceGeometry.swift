import CoreGraphics

/// The five points ArcFace-style networks are aligned on. Origin is bottom left.
public struct FacePoints: Equatable {
    public var leftEye, rightEye, nose, mouthLeft, mouthRight: CGPoint

    public init(leftEye: CGPoint, rightEye: CGPoint, nose: CGPoint, mouthLeft: CGPoint, mouthRight: CGPoint) {
        self.leftEye = leftEye
        self.rightEye = rightEye
        self.nose = nose
        self.mouthLeft = mouthLeft
        self.mouthRight = mouthRight
    }

    public var all: [CGPoint] { [leftEye, rightEye, nose, mouthLeft, mouthRight] }

    public var eyeDistance: CGFloat { hypot(rightEye.x - leftEye.x, rightEye.y - leftEye.y) }

    /// Eye-to-mouth distance relative to eye distance. Changes when a flat photo
    /// is tilted or bent, but not when a person blinks.
    public var proportion: Double {
        let eyes = CGPoint(x: (leftEye.x + rightEye.x) / 2, y: (leftEye.y + rightEye.y) / 2)
        let mouth = CGPoint(x: (mouthLeft.x + mouthRight.x) / 2, y: (mouthLeft.y + mouthRight.y) / 2)
        guard eyeDistance > 0 else { return 0 }
        return Double(hypot(eyes.x - mouth.x, eyes.y - mouth.y) / eyeDistance)
    }
}

public enum FaceAlignment {
    public static let size: CGFloat = 112

    /// ArcFace reference points, flipped to a bottom-left origin.
    public static let template = FacePoints(
        leftEye: CGPoint(x: 38.2946, y: 112 - 51.6963),
        rightEye: CGPoint(x: 73.5318, y: 112 - 51.5014),
        nose: CGPoint(x: 56.0252, y: 112 - 71.7366),
        mouthLeft: CGPoint(x: 41.5493, y: 112 - 92.3655),
        mouthRight: CGPoint(x: 70.7299, y: 112 - 92.2041))

    /// Least-squares similarity transform (rotation, uniform scale, translation).
    public static func transform(from points: FacePoints, to target: FacePoints = template) -> CGAffineTransform? {
        let p = points.all, q = target.all
        let n = CGFloat(p.count)
        let mp = CGPoint(x: p.map(\.x).reduce(0, +) / n, y: p.map(\.y).reduce(0, +) / n)
        let mq = CGPoint(x: q.map(\.x).reduce(0, +) / n, y: q.map(\.y).reduce(0, +) / n)
        var dot: CGFloat = 0, cross: CGFloat = 0, norm: CGFloat = 0
        for (s, t) in zip(p, q) {
            let sx = s.x - mp.x, sy = s.y - mp.y, tx = t.x - mq.x, ty = t.y - mq.y
            dot += sx * tx + sy * ty
            cross += sx * ty - sy * tx
            norm += sx * sx + sy * sy
        }
        guard norm > 1e-6 else { return nil }
        let a = dot / norm, b = cross / norm
        return CGAffineTransform(a: a, b: b, c: -b, d: a,
                                 tx: mq.x - (a * mp.x - b * mp.y),
                                 ty: mq.y - (b * mp.x + a * mp.y))
    }

    /// Height over width of an eye outline, measured along the eye axis.
    public static func eyeOpenness(_ outline: [CGPoint], axis: CGVector) -> Double {
        let length = hypot(axis.dx, axis.dy)
        guard length > 0, outline.count >= 4 else { return 0 }
        let ux = axis.dx / length, uy = axis.dy / length
        let along = outline.map { $0.x * ux + $0.y * uy }
        let across = outline.map { -$0.x * uy + $0.y * ux }
        let width = along.max()! - along.min()!
        guard width > 0 else { return 0 }
        return Double((across.max()! - across.min()!) / width)
    }
}
