import AppKit

// Draw at each icon size so the type and the correction stroke stay sharp.
func drawIcon(_ size: Int) throws -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    defer { NSGraphicsContext.restoreGraphicsState() }
    let scale = CGFloat(size) / 1024
    context.cgContext.scaleBy(x: scale, y: scale)
    let base = NSBezierPath(roundedRect: NSRect(x: 96, y: 96, width: 832, height: 832),
                            xRadius: 194, yRadius: 194)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowOffset = .init(width: 0, height: -19 * scale)
    shadow.shadowBlurRadius = 31 * scale
    shadow.shadowColor = .black.withAlphaComponent(0.25)
    shadow.set()
    NSColor.systemIndigo.setFill()
    base.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: NSColor(srgbRed: 0.16, green: 0.17, blue: 0.68, alpha: 1),
               ending: NSColor(srgbRed: 0.32, green: 0.46, blue: 1, alpha: 1))!.draw(in: base, angle: 77)
    NSColor.white.withAlphaComponent(0.27).setStroke()
    base.lineWidth = 6
    base.stroke()
    let a = NSAttributedString(string: "a", attributes: [
        .font: NSFont.systemFont(ofSize: 692, weight: .bold), .foregroundColor: NSColor.white])
    a.draw(at: NSPoint(x: (1024 - a.size().width) / 2 - 15, y: 247))
    let check = NSBezierPath()
    check.move(to: NSPoint(x: 298, y: 304))
    check.line(to: NSPoint(x: 485, y: 244))
    check.line(to: NSPoint(x: 743, y: 363))
    check.lineCapStyle = .round
    check.lineJoinStyle = .round
    check.lineWidth = 64
    NSColor(srgbRed: 0.47, green: 1, blue: 0.87, alpha: 1).setStroke()
    check.stroke()
    context.flushGraphics()
    return bitmap.representation(using: .png, properties: [:])!
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for multiplier in [1, 2] {
        let suffix = multiplier == 2 ? "@2x" : ""
        let file = "icon_\(size)x\(size)\(suffix).png"
        try drawIcon(size * multiplier).write(to: folder.appendingPathComponent(file))
    }
}
