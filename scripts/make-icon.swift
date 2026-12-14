// Renders the app icon (a keycap with a swap arrow) into Resources/AppIcon.iconset. Run with `make icon`.
import AppKit

let out = URL(fileURLWithPath: "Resources/AppIcon.iconset")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func tinted(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) -> NSImage? {
    guard let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: size, weight: weight)) else { return nil }
    return NSImage(size: sym.size, flipped: false) { rect in
        sym.draw(in: rect)
        color.set()
        rect.fill(using: .sourceAtop)
        return true
    }
}

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    // macOS icon grid: 824/1024 body with shadow room.
    let inset = s * 100 / 1024
    let body = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let shape = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)
    NSGraphicsContext.current?.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
    shadow.shadowBlurRadius = s * 0.02
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.01)
    shadow.set()
    NSGradient(starting: NSColor(red: 0.45, green: 0.42, blue: 0.98, alpha: 1), ending: NSColor(red: 0.24, green: 0.20, blue: 0.78, alpha: 1))!
        .draw(in: shape, angle: -90)
    NSGraphicsContext.current?.restoreGraphicsState()

    // The keycap: a light top face on a darker skirt, slightly below centre.
    let capW = body.width * 0.56
    let cap = NSRect(x: s / 2 - capW / 2, y: s / 2 - capW / 2 - s * 0.01, width: capW, height: capW)
    NSGraphicsContext.current?.saveGraphicsState()
    let capShadow = NSShadow()
    capShadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
    capShadow.shadowBlurRadius = s * 0.035
    capShadow.shadowOffset = NSSize(width: 0, height: -s * 0.02)
    capShadow.set()
    NSColor(red: 0.84, green: 0.85, blue: 0.93, alpha: 1).setFill()
    NSBezierPath(roundedRect: cap, xRadius: capW * 0.2, yRadius: capW * 0.2).fill()
    NSGraphicsContext.current?.restoreGraphicsState()
    let face = cap.insetBy(dx: capW * 0.07, dy: capW * 0.07).offsetBy(dx: 0, dy: capW * 0.04)
    NSGradient(starting: .white, ending: NSColor(red: 0.95, green: 0.95, blue: 0.99, alpha: 1))!
        .draw(in: NSBezierPath(roundedRect: face, xRadius: capW * 0.15, yRadius: capW * 0.15), angle: -90)

    if let arrow = tinted("arrow.left.arrow.right", face.width * 0.42, .bold, NSColor(red: 0.30, green: 0.26, blue: 0.85, alpha: 1)) {
        let sz = arrow.size
        arrow.draw(in: NSRect(x: face.midX - sz.width / 2, y: face.midY - sz.height / 2, width: sz.width, height: sz.height))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try! render(1024).write(to: URL(fileURLWithPath: "Resources/AppIcon.png"))
print("wrote Resources/AppIcon.iconset")
