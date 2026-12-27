// Draws the icon and puts the title on the banner: swift Scripts/artwork.swift
import AppKit

let assets = URL(fileURLWithPath: "assets")

func image(_ width: Int, _ height: Int, _ name: String, _ draw: (CGContext) -> Void) throws {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    draw(NSGraphicsContext.current!.cgContext)
    try bitmap.representation(using: .png, properties: [:])!.write(to: assets.appending(path: name))
}

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255,
        alpha: alpha)
}

func gradient(_ context: CGContext, _ path: CGPath, _ colors: [CGColor]) {
    let box = path.boundingBox
    context.saveGState()
    context.addPath(path)
    context.clip()
    context.drawLinearGradient(
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)!,
        start: CGPoint(x: box.midX, y: box.maxY), end: CGPoint(x: box.midX, y: box.minY), options: [])
    context.restoreGState()
}

func rounded(_ box: CGRect, _ radius: CGFloat) -> CGPath {
    NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius).cgPath
}

func icon(_ context: CGContext) {
    // Apple's grid: an 824-point shape on a 1024-point canvas.
    let base = rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 186)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0, 0.35))
    context.addPath(base)
    context.setFillColor(color(0x2A2358))
    context.fillPath()
    context.restoreGState()
    gradient(context, base, [color(0x1E1B4B), color(0x3B2A63), color(0x7A4274)])

    let card = rounded(CGRect(x: 232, y: 298, width: 560, height: 440), 118)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -22), blur: 60, color: color(0x120E30, 0.6))
    context.addPath(card)
    context.setFillColor(color(0xECE9FA))
    context.fillPath()
    context.restoreGState()
    gradient(context, card, [color(0xFFFFFF), color(0xDCD6F5)])

    context.setStrokeColor(color(0x2A2358))
    context.setLineWidth(38)
    context.setLineCap(.round)
    for x in [400.0, 624.0] {
        context.move(to: CGPoint(x: x - 68, y: 542))
        context.addQuadCurve(to: CGPoint(x: x + 68, y: 542), control: CGPoint(x: x, y: 432))
    }
    context.strokePath()
}

func text(_ string: String, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat, at point: CGPoint) {
    var font = NSFont.systemFont(ofSize: size, weight: weight)
    if let round = font.fontDescriptor.withDesign(.rounded) { font = NSFont(descriptor: round, size: size)! }
    NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: NSColor(white: 1, alpha: alpha)])
        .draw(at: point)
}

try image(1024, 1024, "icon-1024.png", icon)
try image(1280, 640, "banner.png") { _ in
    NSImage(contentsOf: assets.appending(path: "banner-art.png"))!.draw(
        in: NSRect(x: 0, y: 0, width: 1280, height: 640))
    text("Drowse", size: 92, weight: .bold, alpha: 1, at: CGPoint(x: 70, y: 470))
    text("Idle Claude Code sessions go to sleep.", size: 31, weight: .medium, alpha: 0.86, at: CGPoint(x: 75, y: 424))
    text(
        "MCP servers are shared and start on demand.", size: 31, weight: .medium, alpha: 0.6, at: CGPoint(x: 75, y: 382)
    )
}
