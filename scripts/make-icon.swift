// Draws the app icon. Usage: swift scripts/make-icon.swift <folder.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(srgbRed: 0.10, green: 0.45, blue: 0.42, alpha: 1), ending: NSColor(srgbRed: 0.04, green: 0.20, blue: 0.24, alpha: 1))!.draw(in: tile, angle: -90)
    let card = NSBezierPath()
    card.move(to: NSPoint(x: 340, y: 250)); card.line(to: NSPoint(x: 684, y: 250)); card.line(to: NSPoint(x: 684, y: 774))
    card.line(to: NSPoint(x: 450, y: 774)); card.line(to: NSPoint(x: 340, y: 664)); card.close()
    card.lineJoinStyle = .round; card.lineWidth = 44
    NSColor(srgbRed: 0.97, green: 0.95, blue: 0.90, alpha: 1).set(); card.fill(); card.stroke()
    NSColor(srgbRed: 0.04, green: 0.20, blue: 0.24, alpha: 1).set()
    for x in [474, 534, 594, 654] as [CGFloat] { NSBezierPath(roundedRect: NSRect(x: x - 14, y: 650, width: 32, height: 96), xRadius: 8, yRadius: 8).fill() }
    let check = NSBezierPath()
    check.move(to: NSPoint(x: 412, y: 430)); check.line(to: NSPoint(x: 488, y: 354)); check.line(to: NSPoint(x: 622, y: 508))
    check.lineWidth = 56; check.lineCapStyle = .round; check.lineJoinStyle = .round
    NSColor(srgbRed: 0.93, green: 0.42, blue: 0.22, alpha: 1).set(); check.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
for s in [16, 32, 128, 256, 512] {
    try draw(s).write(to: out.appendingPathComponent("icon_\(s)x\(s).png"))
    try draw(s * 2).write(to: out.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
}
