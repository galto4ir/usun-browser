import AppKit
import SwiftUI

/// Usun palette, shared with Usun Terminal.
enum Theme {
    static let sidebarWidth: CGFloat = 240
    static let contentInset: CGFloat = 8

    static let background = Color(hex: 0x0E0F13)
    static let panel = Color(hex: 0x14151B)
    static let border = Color(hex: 0x23252E)
    static let foreground = Color(hex: 0xD9DCE5)
    static let muted = Color(hex: 0x7A8093)
    static let dim = Color(hex: 0x555A6A)
    static let red = Color(hex: 0xFF6B6B)
    /// First profile color; plan 2 makes this per profile.
    static let defaultAccent = Color(hex: 0xF5A524)

    static let nsBackground = NSColor(hex: 0x0E0F13)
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
