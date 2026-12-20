import SwiftUI

/// DroidLayer's look: deep navy surfaces with a lime-to-cyan accent.
enum Theme {
    static let background = Color(hex: 0x0A0E18)
    static let surface = Color(hex: 0x131A29)
    static let surfaceRaised = Color(hex: 0x1B2436)
    static let stroke = Color.white.opacity(0.07)
    static let textPrimary = Color.white
    static let textSecondary = Color(hex: 0x8C96AD)
    static let accent = Color(hex: 0x9BFF5A)
    static let accentAlt = Color(hex: 0x38E1FF)
    static let danger = Color(hex: 0xFF5C7A)

    static let accentGradient = LinearGradient(
        colors: [accent, accentAlt],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        let red = Double((hex >> 16) & 0xFF) / 255
        let green = Double((hex >> 8) & 0xFF) / 255
        let blue = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }
}

struct AccentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Theme.background)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(Theme.accentGradient, in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Rounded card used throughout the app.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
    }
}
