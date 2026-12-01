// swift scripts/make-icon.swift <out.iconset>: a winking face
import AppKit
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: NSColor(srgbRed: 1, green: 0.62, blue: 0.25, alpha: 1),
               ending: NSColor(srgbRed: 0.93, green: 0.27, blue: 0.42, alpha: 1))!.draw(in: tile, angle: -60)
    NSColor.white.setFill(); NSColor.white.setStroke()
    NSBezierPath(ovalIn: NSRect(x: 350, y: 540, width: 92, height: 130)).fill()
    func line(_ a: NSPoint, _ b: NSPoint, _ c1: NSPoint, _ c2: NSPoint) {
        let p = NSBezierPath(); p.lineWidth = 54; p.lineCapStyle = .round
        p.move(to: a); p.curve(to: b, controlPoint1: c1, controlPoint2: c2); p.stroke()
    }
    line(NSPoint(x: 570, y: 590), NSPoint(x: 700, y: 590), NSPoint(x: 600, y: 640), NSPoint(x: 670, y: 640))
    line(NSPoint(x: 350, y: 420), NSPoint(x: 674, y: 420), NSPoint(x: 420, y: 300), NSPoint(x: 604, y: 300))
    return rep.representation(using: .png, properties: [:])!
}
for s in [16, 32, 128, 256, 512] {
    try draw(s).write(to: out.appendingPathComponent("icon_\(s)x\(s).png"))
    try draw(s * 2).write(to: out.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
}
