import AppKit
// 用系统图形绘制应用图标。用法：MakeIcon 输出.iconset
let dir = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px), box = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    let shape = NSBezierPath(roundedRect: box, xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(starting: NSColor(srgbRed: 0.12, green: 0.42, blue: 0.40, alpha: 1), ending: NSColor(srgbRed: 0.05, green: 0.24, blue: 0.27, alpha: 1))!.draw(in: shape, angle: -90)
    func key(_ x: CGFloat, _ y: CGFloat, _ color: NSColor) {   // 两把钥匙，上下相对
        color.set()
        let ring = NSBezierPath(ovalIn: NSRect(x: s * (x - 0.085), y: s * (y - 0.085), width: s * 0.17, height: s * 0.17))
        ring.lineWidth = s * 0.05; ring.stroke()
        let dir: CGFloat = x < 0.5 ? 1 : -1, p = NSBezierPath()
        p.move(to: NSPoint(x: s * (x + dir * 0.085), y: s * y)); p.line(to: NSPoint(x: s * (x + dir * 0.40), y: s * y))
        for t in [0.29, 0.385] as [CGFloat] { p.move(to: NSPoint(x: s * (x + dir * t), y: s * y)); p.line(to: NSPoint(x: s * (x + dir * t), y: s * (y - 0.075))) }
        p.lineWidth = s * 0.05; p.stroke()
    }
    key(0.30, 0.63, .white); key(0.70, 0.38, NSColor(srgbRed: 1, green: 0.80, blue: 0.36, alpha: 1))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: URL(fileURLWithPath: "\(dir)/icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: URL(fileURLWithPath: "\(dir)/icon_\(size)x\(size)@2x.png"))
}
