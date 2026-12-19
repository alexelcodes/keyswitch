// Draws the app icon in the Liquid Glass style: swap arrows on a graphite tile.
// The upper arrow is white, the lower one blue — two layouts, back and forth.
// Run: swift scripts/make-icon.swift Resources/AppIcon.icns
import AppKit

let output = CommandLine.arguments.dropFirst().first ?? "Resources/AppIcon.icns"

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

func withShadow(_ color: NSColor, blur: CGFloat, offsetY: CGFloat, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color
    shadow.shadowBlurRadius = blur
    shadow.shadowOffset = NSSize(width: 0, height: offsetY)
    shadow.set()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

/// Graphite glass tile: a dark gradient, a soft light on top and a rim that fades downward.
func drawTile(_ tile: NSBezierPath, in body: NSRect, s: CGFloat) {
    withShadow(NSColor.black.withAlphaComponent(0.3), blur: 24 * s, offsetY: -10 * s) {
        NSColor.black.setFill()
        tile.fill()
    }
    NSGraphicsContext.saveGraphicsState()
    tile.addClip()
    NSGradient(starting: color(0x4A4A4F), ending: color(0x1C1C1E))!.draw(in: body, angle: -90)
    NSGradient(starting: NSColor.white.withAlphaComponent(0.18), ending: NSColor.white.withAlphaComponent(0))!
        .draw(in: NSRect(x: body.minX, y: body.midY - 40 * s, width: body.width, height: body.height * 0.55), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // Rim: the stroke itself is filled with a gradient, so there is no seam.
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    context.saveGState()
    context.addPath(tile.cgPath)
    context.setLineWidth(3 * s)
    context.replacePathWithStrokedPath()
    context.clip()
    NSGradient(starting: NSColor.white.withAlphaComponent(0.45), ending: NSColor.white.withAlphaComponent(0.08))!
        .draw(in: body.insetBy(dx: -4 * s, dy: -4 * s), angle: -90)
    context.restoreGState()
}

/// The swap arrows, each arrow in its own gradient with a light on its upper part.
func drawArrows(size: CGFloat, center: NSPoint) {
    let config = NSImage.SymbolConfiguration(pointSize: size, weight: .bold)
    guard let image = NSImage(systemSymbolName: "arrow.left.arrow.right", accessibilityDescription: nil)?
        .withSymbolConfiguration(config) else { return }
    let rect = NSRect(
        x: center.x - image.size.width / 2,
        y: center.y - image.size.height / 2,
        width: image.size.width,
        height: image.size.height
    )
    var proposed = rect
    guard let mask = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil),
          let context = NSGraphicsContext.current?.cgContext else { return }

    // The arrowheads reach past the middle (the upper one on the left, the lower one on the right),
    // so the arrows are separated by a slanted line, not a horizontal one.
    let tilt = rect.height * 0.18
    let upper = NSBezierPath()
    upper.move(to: NSPoint(x: rect.minX, y: rect.midY - tilt))
    upper.line(to: NSPoint(x: rect.maxX, y: rect.midY + tilt))
    upper.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
    upper.line(to: NSPoint(x: rect.minX, y: rect.maxY))
    upper.close()
    let lower = NSBezierPath()
    lower.move(to: NSPoint(x: rect.minX, y: rect.midY - tilt))
    lower.line(to: NSPoint(x: rect.maxX, y: rect.midY + tilt))
    lower.line(to: NSPoint(x: rect.maxX, y: rect.minY))
    lower.line(to: NSPoint(x: rect.minX, y: rect.minY))
    lower.close()

    let parts: [(NSBezierPath, UInt32, UInt32)] = [
        (upper, 0xFFFFFF, 0xD8D8DE), // white
        (lower, 0x5AA8FF, 0x1F6BFF), // blue
    ]
    for (region, top, bottom) in parts {
        context.saveGState()
        context.clip(to: rect, mask: mask)
        region.addClip()
        let bounds = region.bounds
        NSGradient(starting: color(top), ending: color(bottom))!.draw(in: bounds, angle: -90)
        NSGradient(starting: NSColor.white.withAlphaComponent(0.3), ending: NSColor.white.withAlphaComponent(0))!
            .draw(in: NSRect(x: bounds.minX, y: bounds.midY, width: bounds.width, height: bounds.height / 2), angle: -90)
        context.restoreGState()
    }
}

func render(size: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(size) / 1024

    // macOS icon grid: an 824×824 body with a 100 margin and a ~185 corner radius.
    let body = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    drawTile(NSBezierPath(roundedRect: body, xRadius: 185 * s, yRadius: 185 * s), in: body, s: s)
    drawArrows(size: 360 * s, center: NSPoint(x: 512 * s, y: 512 * s))

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(size: base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(size: base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", output]
try iconutil.run()
iconutil.waitUntilExit()
print(iconutil.terminationStatus == 0 ? "Done: \(output)" : "iconutil failed")
