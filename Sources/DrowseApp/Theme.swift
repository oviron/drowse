import AppKit
import SwiftUI

extension Color {
    /// Awake.
    static let amber = Color(light: 0xD98A1F, dark: 0xFFB347)
    /// Asleep.
    static let dusk = Color(light: 0x6354B4, dark: 0xA79DF0)
    /// Buttons and switches; white text is readable on it.
    static let action = Color(light: 0x6354B4, dark: 0x8579DE)
    /// On the night sky, in light and dark mode alike.
    static let moon = Color(red: 1, green: 0.78, blue: 0.47)
    /// Solid, because grey text on the see-through popover is hard to read over a bright window.
    static let panel = Color(light: 0xF1EFF5, dark: 0x24222D)
    static let tab = Color(light: 0xFFFFFF, dark: 0xFFFFFF, darkOpacity: 0.2)
    static let card = Color(light: 0xFFFFFF, dark: 0xFFFFFF, lightOpacity: 0.85, darkOpacity: 0.06)

    private init(light: Int, dark: Int, lightOpacity: Double = 1, darkOpacity: Double = 1) {
        func color(_ hex: Int, _ opacity: Double) -> NSColor {
            NSColor(
                srgbRed: Double(hex >> 16) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255,
                alpha: opacity)
        }
        self.init(
            nsColor: NSColor(name: nil) {
                $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? color(dark, darkOpacity) : color(light, lightOpacity)
            })
    }
}

/// A heading, something at its right, and a card with rows.
struct CardGroup<Accessory: View, Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                accessory
            }
            .padding(.horizontal, 4)
            Card { content }
        }
    }
}

extension CardGroup where Accessory == EmptyView {
    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(title: title, accessory: { EmptyView() }, content: content)
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Color.card, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator.opacity(0.6)) }
            .clipShape(.rect(cornerRadius: 10))
    }
}

/// A row that opens in place when it is clicked.
struct Row<Icon: View, Trailing: View, Details: View>: View {
    static var inset: CGFloat { 42 }
    let title: String
    let subtitle: String
    @Binding var isOpen: Bool
    @ViewBuilder var icon: Icon
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var details: Details
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    isOpen.toggle()
                } label: {
                    HStack(spacing: 10) {
                        icon.frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(.system(size: 13, weight: .medium)).lineLimit(isOpen ? nil : 1)
                            Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityHint(Text("Shows what you can do with it"))
                trailing
                Button {
                    isOpen.toggle()
                } label: {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isHovered ? .secondary : .tertiary).rotationEffect(.degrees(isOpen ? 90 : 0))
                        .frame(width: 12, height: 28).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityHidden(true)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            if isOpen {
                VStack(alignment: .leading, spacing: 10) { details }
                    .padding(.leading, Self.inset).padding(.trailing, 12).padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color.primary.opacity(isOpen ? 0.05 : isHovered ? 0.04 : 0))
        .contentShape(.rect).onHover { isHovered = $0 }
    }
}

/// Rows with lines between them.
struct Rows<Item: Identifiable, Content: View>: View {
    let items: [Item]
    @ViewBuilder var row: (Item) -> Content

    var body: some View {
        ForEach(items) { item in
            if item.id != items.first?.id { Divider().padding(.leading, 42) }
            row(item)
        }
    }
}

/// An explanation inside an open row.
struct Explanation: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }
}

/// The night sky at the top of a page: what matters most, in one glance.
struct Hero<Accessory: View>: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    var size: CGFloat = 21
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: size, weight: .semibold)).foregroundStyle(.white).monospacedDigit()
                Text(subtitle).foregroundStyle(.white.opacity(0.78))
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            accessory
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [Color(red: 0.51, green: 0.28, blue: 0.48), Color(red: 0.13, green: 0.12, blue: 0.32)],
                startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: 12)
        )
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.12)) }
    }
}

/// The one button on the night sky.
struct MoonButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color(red: 0.12, green: 0.11, blue: 0.29))
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Color.moon, in: .rect(cornerRadius: 8))
            .opacity(!isEnabled ? 0.5 : configuration.isPressed ? 0.8 : 1).contentShape(.rect)
    }
}
