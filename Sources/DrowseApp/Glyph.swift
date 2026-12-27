import AppKit
import SwiftUI

extension Color {
    /// Awake.
    static let amber = Color(red: 1, green: 0.70, blue: 0.28)
    /// Asleep.
    static let dusk = Color(red: 0.56, green: 0.52, blue: 0.86)
}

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

/// An open eye for a session that is awake, a closed one for a session that sleeps.
struct Eye: View {
    let isAsleep: Bool

    var body: some View {
        Canvas { context, size in
            let middle = CGPoint(x: size.width / 2, y: size.height / 2)
            if isAsleep {
                var lid = Path()
                lid.move(to: CGPoint(x: middle.x - 5, y: middle.y - 1.5))
                lid.addQuadCurve(
                    to: CGPoint(x: middle.x + 5, y: middle.y - 1.5), control: CGPoint(x: middle.x, y: middle.y + 6))
                context.stroke(lid, with: .color(.dusk), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            } else {
                context.fill(
                    Path(ellipseIn: CGRect(x: middle.x - 4, y: middle.y - 4, width: 8, height: 8)), with: .color(.amber)
                )
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}
