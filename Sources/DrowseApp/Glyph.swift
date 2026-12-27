import AppKit
import SwiftUI

/// The mark of Drowse: a window with its eyes closed.
enum Glyph {
    /// Draws into a square of 18 points.
    static func draw(in context: CGContext, size: CGFloat) {
        let unit = size / 18
        context.setLineCap(.round)
        context.setLineWidth(1.5 * unit)
        let card = CGRect(x: 1.75 * unit, y: 3 * unit, width: 14.5 * unit, height: 12 * unit)
        context.addPath(CGPath(roundedRect: card, cornerWidth: 3.6 * unit, cornerHeight: 3.6 * unit, transform: nil))
        for x in [6.0, 12.0] {
            context.move(to: CGPoint(x: (x - 1.7) * unit, y: 9.6 * unit))
            context.addQuadCurve(
                to: CGPoint(x: (x + 1.7) * unit, y: 9.6 * unit), control: CGPoint(x: x * unit, y: 6.8 * unit))
        }
        context.strokePath()
    }

    static var menuBarImage: NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(in: context, size: bounds.width)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Drowse"
        return image
    }
}

/// A light for what is awake, an eye with its lashes down for what sleeps.
struct Eye: View {
    let isAsleep: Bool

    var body: some View {
        Canvas { context, size in
            let middle = CGPoint(x: size.width / 2, y: size.height / 2)
            if isAsleep {
                var lid = Path()
                lid.move(to: CGPoint(x: middle.x - 7, y: middle.y - 2))
                lid.addQuadCurve(
                    to: CGPoint(x: middle.x + 7, y: middle.y - 2), control: CGPoint(x: middle.x, y: middle.y + 5))
                for (x, y, side) in [(-4.5, 0.1, -1.6), (0.0, 1.5, 0.0), (4.5, 0.1, 1.6)] {
                    lid.move(to: CGPoint(x: middle.x + x, y: middle.y + y))
                    lid.addLine(to: CGPoint(x: middle.x + x + side, y: middle.y + y + 3))
                }
                context.stroke(lid, with: .color(.dusk), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            } else {
                for (radius, opacity) in [(7.0, 0.25), (4.0, 1.0)] {
                    context.fill(
                        Path(
                            ellipseIn: CGRect(
                                x: middle.x - radius, y: middle.y - radius, width: radius * 2, height: radius * 2)),
                        with: .color(.amber.opacity(opacity)))
                }
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}
