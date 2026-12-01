import CoreImage
import CoreML
import CoreVideo
import Vision

public struct FaceObservation {
    public let points: FacePoints
    /// Normalised to the image, origin bottom left.
    public let box: CGRect
    public let widthInPixels: CGFloat
    /// The more open of the two eyes, so that both must close for a blink.
    public let eyeOpenness: Double
    public let yaw, pitch: Double
    public let faceCount: Int
}

/// Finds the largest face with Apple's Vision framework. Not thread safe.
public final class FaceDetector {
    private let sequence = VNSequenceRequestHandler()

    public init() {}

    public func detect(in buffer: CVPixelBuffer) throws -> FaceObservation? {
        // The landmarks request alone reports yaw in 45 degree steps and no
        // pitch at all. Only this detector measures the pose continuously.
        let rectangles = VNDetectFaceRectanglesRequest()
        rectangles.revision = VNDetectFaceRectanglesRequestRevision3
        try sequence.perform([rectangles], on: buffer)
        let faces = rectangles.results ?? []
        guard let largest = faces.max(by: { $0.boundingBox.width < $1.boundingBox.width }) else { return nil }

        let request = VNDetectFaceLandmarksRequest()
        request.inputFaceObservations = [largest]
        request.revision = VNDetectFaceLandmarksRequestRevision3
        request.constellation = .constellation76Points
        try sequence.perform([request], on: buffer)
        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        guard let face = request.results?.first else { return nil }
        return Self.observation(face, pose: largest, count: faces.count, size: size)
    }

    static func observation(_ face: VNFaceObservation, pose: VNFaceObservation, count: Int,
                            size: CGSize) -> FaceObservation? {
        guard let marks = face.landmarks,
              let eyeA = marks.leftEye?.pointsInImage(imageSize: size), eyeA.count >= 4,
              let eyeB = marks.rightEye?.pointsInImage(imageSize: size), eyeB.count >= 4,
              let crest = marks.noseCrest?.pointsInImage(imageSize: size), !crest.isEmpty,
              let lips = marks.outerLips?.pointsInImage(imageSize: size), lips.count >= 4
        else { return nil }

        // Order by position in the image rather than relying on anatomical naming.
        var (l, r) = (centre(eyeA), centre(eyeB))
        if l.x > r.x { swap(&l, &r) }
        let axis = CGVector(dx: r.x - l.x, dy: r.y - l.y)
        func along(_ p: CGPoint) -> CGFloat { p.x * axis.dx + p.y * axis.dy }
        func down(_ p: CGPoint) -> CGFloat { p.x * axis.dy - p.y * axis.dx }
        guard let mouthLeft = lips.min(by: { along($0) < along($1) }),
              let mouthRight = lips.max(by: { along($0) < along($1) }),
              let nose = crest.max(by: { down($0) < down($1) }) else { return nil }

        return FaceObservation(
            points: FacePoints(leftEye: l, rightEye: r, nose: nose, mouthLeft: mouthLeft, mouthRight: mouthRight),
            box: face.boundingBox,
            widthInPixels: face.boundingBox.width * size.width,
            eyeOpenness: max(FaceAlignment.eyeOpenness(eyeA, axis: axis),
                             FaceAlignment.eyeOpenness(eyeB, axis: axis)),
            yaw: pose.yaw?.doubleValue ?? 0,
            pitch: pose.pitch?.doubleValue ?? 0,
            faceCount: count)
    }

    private static func centre(_ points: [CGPoint]) -> CGPoint {
        let n = CGFloat(points.count)
        return CGPoint(x: points.map(\.x).reduce(0, +) / n, y: points.map(\.y).reduce(0, +) / n)
    }
}

/// Turns an aligned face into a unit-length vector. Not thread safe.
public final class FaceEmbedder {
    public enum Failure: Error { case alignment, output }

    private let model: MLModel
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private var target: CVPixelBuffer

    public init(modelURL: URL) throws {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        model = try MLModel(contentsOf: modelURL, configuration: config)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 112, 112, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &buffer)
        guard let buffer else { throw Failure.alignment }
        target = buffer
    }

    public func embed(_ buffer: CVPixelBuffer, points: FacePoints) throws -> [Float] {
        guard let t = FaceAlignment.transform(from: points) else { throw Failure.alignment }
        let image = CIImage(cvPixelBuffer: buffer)
            .clampedToExtent()
            .transformed(by: t, highQualityDownsample: true)
        context.render(image, to: target, bounds: CGRect(x: 0, y: 0, width: 112, height: 112), colorSpace: colorSpace)
        let input = try MLDictionaryFeatureProvider(dictionary: ["face": MLFeatureValue(pixelBuffer: target)])
        guard let out = try model.prediction(from: input).featureValue(for: "embedding")?.multiArrayValue,
              out.count == 512 else { throw Failure.output }
        return try Embedding.normalised((0..<out.count).map { out[$0].floatValue })
    }
}

public enum Embedding {
    public static func normalised(_ v: [Float]) throws -> [Float] {
        let norm = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard norm.isFinite, norm > 1e-6 else { throw FaceEmbedder.Failure.output }
        return v.map { $0 / norm }
    }

    /// Cosine similarity of two unit vectors. Anything malformed scores -1.
    public static func similarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return -1 }
        let s = zip(a, b).reduce(Float(0)) { $0 + $1.0 * $1.1 }
        return s.isFinite ? s : -1
    }
}
