import AppKit
import SwiftUI
import UsunCore

/// USUN brand tokens (docs/brand/usun-brand-guidelines.md, spec §5). Dark surfaces stay
/// dominant: blue and violet are for highlights only, the gradient for primary buttons.
enum Theme {
    static let sidebarWidth: CGFloat = 240
    static let contentInset: CGFloat = 8

    static let background = Color(hex: 0x050816)   // Deep Space
    static let panel = Color(hex: 0x0B1230)        // Midnight Navy
    static let border = Color(hex: 0x1C2547)       // a navy line between the two
    static let foreground = Color(hex: 0xFFFFFF)   // Pure White
    static let muted = Color(hex: 0xA1A9BC)        // Silver Gray
    static let dim = Color(hex: 0x5B6380)          // disabled controls
    static let red = Color(hex: 0xFF6B6B)

    static let astralBlue = Color(hex: 0x00C2FF)
    static let cosmicViolet = Color(hex: 0x6366FF)
    static let nebulaPurple = Color(hex: 0x8B5CF6)
    /// The first profile's color, and the accent where no profile applies.
    static let defaultAccent = astralBlue

    /// The signature gradient (#00C2FF → #6366FF → #8B5CF6), for primary buttons only.
    static let signature = LinearGradient(
        colors: [astralBlue, cosmicViolet, nebulaPurple], startPoint: .leading, endPoint: .trailing
    )

    // Sidebar (Arc-like): one rounded translucent panel; rows are plain until hovered or
    // selected, the selected one a soft light pill.
    static let panelRadius: CGFloat = 12
    /// The top row shared with the traffic lights (their centre is 16 pt down); the
    /// sidebar panel starts below it.
    static let titlebarRowHeight: CGFloat = 32
    static let tabRowHeight: CGFloat = 34
    static let rowRadius: CGFloat = 10
    static let rowText = Color.white.opacity(0.92)
    static let rowHover = Color.white.opacity(0.06)
    static let selectionFill = Color.white.opacity(0.12)
    static let hairline = Color.white.opacity(0.08)

    /// The one spring for sidebar motion: profile slides, the selection pill, tab rows,
    /// profile icons.
    static let spring = Animation.spring(response: 0.35, dampingFraction: 0.85)
    /// What replaces motion when the user asked macOS to reduce it.
    static let crossFade = Animation.easeInOut(duration: 0.2)

    /// System Settings › Accessibility › Display › Reduce motion (views use the
    /// `accessibilityReduceMotion` environment value instead, which updates them).
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static let nsBackground = NSColor(hex: 0x050816)
    static let nsBorder = NSColor(hex: 0x1C2547)

    /// Interface text: Inter (bundled). 13 pt is the base size; labels use .medium.
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Inter", size: size).weight(weight)
    }

    /// Headings: Sora (bundled).
    static func display(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .custom("Sora", size: size).weight(weight)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

extension Color {
    /// A profile's "#rrggbb" color (Astral Blue if it can't be read).
    init(profileHex: String) {
        self.init(hex: ProfilePalette.rgb(fromHex: profileHex) ?? 0x00C2FF)
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// Window frame tinted with the profile color (13% at the top, 5% at the bottom, over `panel`).
struct ProfileBackground: View {
    let accent: Color

    var body: some View {
        LinearGradient(colors: [accent.opacity(0.13), accent.opacity(0.05)], startPoint: .top, endPoint: .bottom)
            .background(Theme.panel)
            .ignoresSafeArea()
    }
}
