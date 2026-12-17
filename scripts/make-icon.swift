// 앱 아이콘 생성: swift scripts/make-icon.swift Resources/AppIcon.icns
import AppKit

let out = CommandLine.arguments[1]
let set = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)

func png(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform()
    t.scale(by: CGFloat(px) / 1024)
    t.concat()
    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(srgbRed: 0.22, green: 0.25, blue: 0.36, alpha: 1),
               ending: NSColor(srgbRed: 0.11, green: 0.12, blue: 0.19, alpha: 1))!.draw(in: body, angle: -90)
    NSColor.white.withAlphaComponent(0.9).setStroke()
    let frame = NSBezierPath(roundedRect: NSRect(x: 250, y: 250, width: 524, height: 524), xRadius: 50, yRadius: 50)
    frame.lineWidth = 36
    frame.setLineDash([110, 70], count: 2, phase: 0)
    frame.stroke()
    NSColor(srgbRed: 0.98, green: 0.28, blue: 0.25, alpha: 1).set()
    let shaft = NSBezierPath()
    shaft.move(to: NSPoint(x: 330, y: 330))
    shaft.line(to: NSPoint(x: 590, y: 590))
    shaft.lineWidth = 84
    shaft.lineCapStyle = .round
    shaft.stroke()
    let head = NSBezierPath()
    head.move(to: NSPoint(x: 740, y: 740))
    head.line(to: NSPoint(x: 460, y: 660))
    head.line(to: NSPoint(x: 660, y: 460))
    head.close()
    head.fill()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try png(size).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try png(size * 2).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let p = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set.path, "-o", out])
p.waitUntilExit()
try FileManager.default.removeItem(at: set)
exit(p.terminationStatus)
