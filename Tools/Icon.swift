import AppKit

let logo = NSImage(contentsOfFile: "Tools/Typo.svg")!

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
    let base = NSRect(x: 96, y: 96, width: 832, height: 832)
    let shadow = NSShadow()
    shadow.shadowOffset = .init(width: 0, height: -19 * scale)
    shadow.shadowBlurRadius = 31 * scale
    shadow.shadowColor = .black.withAlphaComponent(0.20)
    shadow.set()
    logo.draw(in: base)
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
