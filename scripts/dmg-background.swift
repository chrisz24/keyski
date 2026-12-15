import AppKit

// Finder combines the two resolutions into a single background via dmgbuild.
for scale in [1, 2] {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600 * scale, pixelsHigh: 340 * scale,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    let lavender = NSColor(srgbRed: 0.92, green: 0.92, blue: 1.0, alpha: 1)
    NSGradient(starting: lavender, ending: .white)!.draw(in: NSRect(x: 0, y: 0, width: 600, height: 340), angle: -90)
    func label(_ text: String, y: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
        let line = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color
        ])
        line.draw(at: NSPoint(x: (600 - line.size().width) / 2, y: y))
    }
    label("Install Keyski", y: 274, size: 26, weight: .bold,
          color: NSColor(srgbRed: 0.14, green: 0.12, blue: 0.32, alpha: 1))
    label("Drag Keyski to the Applications folder.", y: 246, size: 16, weight: .regular,
          color: NSColor(srgbRed: 0.28, green: 0.27, blue: 0.43, alpha: 1))
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 264, y: 158))
    arrow.line(to: NSPoint(x: 336, y: 158))
    arrow.move(to: NSPoint(x: 318, y: 176))
    arrow.line(to: NSPoint(x: 336, y: 158))
    arrow.line(to: NSPoint(x: 318, y: 140))
    arrow.lineWidth = 6
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    NSColor(srgbRed: 0.30, green: 0.26, blue: 0.85, alpha: 1).setStroke()
    arrow.stroke()
    NSGraphicsContext.restoreGraphicsState()
    let output = CommandLine.arguments[1] + (scale == 1 ? ".png" : "@2x.png")
    try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
}
