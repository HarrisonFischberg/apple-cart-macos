import SwiftUI

extension View {
    func panelBackground() -> some View {
        background {
            LinearGradient(colors: [Palette.accent.opacity(0.05), .clear, Color.purple.opacity(0.065)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .background(Palette.ground)
        }
    }

    func panelSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return background(Palette.tile, in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.085), lineWidth: 0.75).allowsHitTesting(false))
    }

    /// The one card each tool view sits in.
    func toolCard() -> some View {
        padding(11).frame(maxWidth: .infinity, alignment: .leading)
            .panelSurface()
    }

    /// Page padding shared by every tool view (same as Keep awake).
    func toolPage() -> some View {
        font(.callout).controlSize(.small).padding(.horizontal, 14).padding(.vertical, 4)
    }
}

/// Small uppercase label that names a block inside a tool view.
struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).textCase(.uppercase).tracking(0.75).font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Palette.secondary).accessibilityAddTraits(.isHeader)
    }
}

/// The headline of a card: what is going on right now.
struct StatusText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 13, weight: .medium)) }
}

extension Text {
    func hint() -> some View { font(.callout).foregroundStyle(Palette.secondary) }
}

/// Leading symbol and trailing value used by panel tools.
struct ToolHeading: View {
    let title: String
    let symbol: String
    var value: String? = nil

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(Palette.accent).frame(width: 18).accessibilityHidden(true)
            StatusText(title)
            Spacer(minLength: 6)
            if let value {
                Text(value).monospacedDigit().foregroundStyle(Palette.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
