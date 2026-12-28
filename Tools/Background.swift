import AppKit

// The picture behind the icons in the disk image: an arrow to Applications.
for scale in [1, 2] {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 560 * scale, pixelsHigh: 340 * scale, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = NSSize(width: 560, height: 340)
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSColor(srgbRed: 1, green: 243/255, blue: 230/255, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: 560, height: 340).fill()
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 245, y: 178))
    arrow.line(to: NSPoint(x: 315, y: 178))
    arrow.move(to: NSPoint(x: 295, y: 198))
    arrow.line(to: NSPoint(x: 315, y: 178))
    arrow.line(to: NSPoint(x: 295, y: 158))
    arrow.lineWidth = 7
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    NSColor(srgbRed: 224/255, green: 64/255, blue: 47/255, alpha: 1).setStroke()
    arrow.stroke()
    let text = NSAttributedString(string: "Drag the app into Applications, then open it there.", attributes: [
        .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor(srgbRed: 29/255, green: 29/255, blue: 31/255, alpha: 1)])
    text.draw(at: NSPoint(x: (560 - text.size().width) / 2, y: 44))
    let name = scale == 1 ? "background.png" : "background@2x.png"
    try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name))
}
