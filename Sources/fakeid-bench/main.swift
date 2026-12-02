// Measures the real pipeline (Vision landmarks -> alignment -> Core ML) on
// image pairs. Usage: fakeid-bench <model.mlmodelc> <pairs.txt>
// pairs.txt: "<0|1>\t<image a>\t<image b>" per line, 1 = same person.
import CoreImage
import CoreVideo
import FakeIDCore
import Foundation
import ImageIO

let args = CommandLine.arguments
guard args.count == 3 else { print("usage: fakeid-bench <model.mlmodelc> <pairs.txt>"); exit(2) }
let embedder = try FaceEmbedder(modelURL: URL(fileURLWithPath: args[1]))
print(embedder.engine, Int(embedder.milliseconds), "ms, agreement", embedder.agreementWithCPU ?? -1)
let context = CIContext()

func pixelBuffer(_ path: String) -> CVPixelBuffer? {
    guard let image = CIImage(contentsOf: URL(fileURLWithPath: path)) else { return nil }
    var out: CVPixelBuffer?
    CVPixelBufferCreate(nil, Int(image.extent.width), Int(image.extent.height), kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &out)
    if let out { context.render(image, to: out) }
    return out
}

var cache: [String: [Float]?] = [:]
var yaws: [Double] = [], pitches: [Double] = []
func vector(_ path: String) -> [Float]? {
    if let hit = cache[path] { return hit }
    var result: [Float]?
    if let b = pixelBuffer(path), let f = try? FaceDetector().detect(in: b) {
        yaws.append(f.yaw)
        pitches.append(f.pitch)
        result = try? embedder.embed(b, points: f.points)
    }
    cache[path] = result
    return result
}

var same: [Float] = [], different: [Float] = [], failed = 0
let clock = Date()
for line in try String(contentsOfFile: args[2], encoding: .utf8).split(separator: "\n") {
    let f = line.split(separator: "\t").map(String.init)
    guard f.count == 3 else { continue }
    guard let a = vector(f[1]), let b = vector(f[2]) else { failed += 1; continue }
    let s = Embedding.similarity(a, b)
    if f[0] == "1" { same.append(s) } else { different.append(s) }
}
print("same \(same.count)  different \(different.count)  no face \(failed)")
print(String(format: "%.1f ms per image", Date().timeIntervalSince(clock) * 1000 / Double(max(cache.count, 1))))
for (name, v) in [("yaw", yaws), ("pitch", pitches)] {
    let s = v.sorted()
    if !s.isEmpty { print(String(format: "\(name): %d distinct, 5%% %.2f  median %.2f  95%% %.2f", Set(s).count, s[s.count / 20], s[s.count / 2], s[s.count * 19 / 20])) }
}
print("threshold  false accept  false reject")
for t in stride(from: Float(0.2), through: 0.6, by: 0.05) {
    let far = Double(different.filter { $0 >= t }.count) / Double(max(different.count, 1))
    let frr = Double(same.filter { $0 < t }.count) / Double(max(same.count, 1))
    print(String(format: "%.2f       %.4f%%      %.3f%%", t, far * 100, frr * 100))
}
print("highest different-person score:", different.max() ?? 0)
