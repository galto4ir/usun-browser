import AppKit
import SwiftUI
import UsunCore

/// USUN brand tokens (docs/brand/usun-brand-guidelines.md, spec §5). Dark surfaces stay
/// dominant: blue and violet are for highlights only, the gradient for primary buttons.
enum Theme {
    static let contentInset: CGFloat = 8

    static let background = Color(hex: 0x050816)   // Deep Space
    static let panel = Color(hex: 0x0B1230)        // Midnight Navy
    static let border = Color(hex: 0x1C2547)       // a navy line between the two
    static let foreground = Color(hex: 0xFFFFFF)   // Pure White
    static let muted = Color(hex: 0xA1A9BC)        // Silver Gray
    static let red = Color(hex: 0xFF6B6B)

    static let astralBlue = Color(hex: 0x00C2FF)
    /// The deep navy of the logo's sky (Adobe RGB 0.052, 0.089, 0.219).
    static let logoBlue = Color(hex: 0x000F36)
    static let cosmicViolet = Color(hex: 0x6366FF)
    static let nebulaPurple = Color(hex: 0x8B5CF6)
    /// The first profile's color, and the accent where no profile applies.
    static let defaultAccent = astralBlue

    /// The signature gradient (#00C2FF → #6366FF → #8B5CF6), for primary buttons only.
    static let signature = LinearGradient(
        colors: [astralBlue, cosmicViolet, nebulaPurple], startPoint: .leading, endPoint: .trailing
    )

    // Sidebar (Arc-like): rows are plain until hovered or selected, the selected one a
    // soft light pill. Its colours come from the profile's theme (`themePalette`).
    static let panelRadius: CGFloat = 12
    /// The top row shared with the traffic lights (their centre is 16 pt down); the
    /// sidebar panel starts below it.
    static let titlebarRowHeight: CGFloat = 32
    /// The traffic lights and the space after them, from the sidebar panel's edge.
    static let trafficLightsWidth: CGFloat = 64
    static let tabRowHeight: CGFloat = 34
    /// Tab rows: SF Pro (the system font, as in Arc) 14 regular.
    static let rowFont = Font.system(size: 14, weight: .regular)
    /// Folder rows: like tab rows, semibold, so folders stand out from tabs.
    static let folderFont = Font.system(size: 14, weight: .semibold)
    /// The favorites grid's tiles.
    static let favoriteColumns = 4
    static let favoriteTileHeight: CGFloat = 48
    static let rowRadius: CGFloat = 10
    /// The command bar's line between the field and the results.
    static let hairline = Color.white.opacity(0.08)

    /// The one spring for sidebar motion: profile slides, the selection pill, tab rows,
    /// profile icons.
    static let spring = Animation.spring(response: 0.35, dampingFraction: 0.85)
    /// A folder opening or closing: short, so the sidebar's rows are laid out for few
    /// frames (each one costs SwiftUI a pass over every row: the spring's long settling
    /// made the toggle feel slow, bench-library).
    static let folderToggle = Animation.easeOut(duration: 0.16)

    /// Runs `change` (a folder opening or closing) with its own quick animation: the
    /// sidebar's spring for moved rows stays out of it.
    static func animateFolderToggle(_ change: () -> Void) {
        var transaction = Transaction(animation: reduceMotion ? crossFade : folderToggle)
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }
    /// What replaces motion when the user asked macOS to reduce it.
    static let crossFade = Animation.easeInOut(duration: 0.2)

    /// System Settings › Accessibility › Display › Reduce motion (views use the
    /// `accessibilityReduceMotion` environment value instead, which updates them).
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static let nsBackground = NSColor(hex: 0x050816)
    static let nsBorder = NSColor(hex: 0x1C2547)

    /// Interface text: SF Pro, the system font (as in Arc). 13 pt is the base size; labels
    /// use .medium. Inter stays bundled for the brand's own pages.
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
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

extension ThemeColor {
    /// The SwiftUI colour (sRGB, with its alpha).
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
}

extension ProfileRecord {
    /// The colours its sidebar and window frame are drawn with (`ProfileTheme.palette`).
    var palette: ThemePalette { theme.palette(color: color) }
}

extension ThemePalette {
    /// The palette before themes, used where no profile applies.
    static let fallback = ProfileRecord.firstProfile.palette

    /// `a` moved towards `b` by `amount` (0 is `a`, 1 is `b`), every colour and opacity
    /// alike. For the frame and bars during a profile slide. The text is light while the
    /// mix is closer to the profile with light text.
    static func mix(_ a: ThemePalette, _ b: ThemePalette, _ amount: Double) -> ThemePalette {
        let t = min(max(amount, 0), 1)
        if t == 0 { return a }
        if t == 1 { return b }
        return ThemePalette(
            background: ThemeColor.mix(a.background, b.background, t),
            primaryText: ThemeColor.mix(a.primaryText, b.primaryText, t),
            secondaryText: ThemeColor.mix(a.secondaryText, b.secondaryText, t),
            tertiaryText: ThemeColor.mix(a.tertiaryText, b.tertiaryText, t),
            selection: ThemeColor.mix(a.selection, b.selection, t),
            hover: ThemeColor.mix(a.hover, b.hover, t),
            hasLightText: t < 0.5 ? a.hasLightText : b.hasLightText,
            backgroundOpacity: a.backgroundOpacity + (b.backgroundOpacity - a.backgroundOpacity) * t,
            grainOpacity: a.grainOpacity + (b.grainOpacity - a.grainOpacity) * t
        )
    }

    /// A hairline between sections (the Today divider).
    var hairline: ThemeColor { primaryText.withAlpha(hasLightText ? 0.10 : 0.12) }
    /// The address pill's fill (brighter under the pointer).
    func addressFill(hovering: Bool) -> ThemeColor {
        hasLightText
            ? ThemeColor(red: 1, green: 1, blue: 1, alpha: hovering ? 0.13 : 0.08)
            : ThemeColor(red: 1, green: 1, blue: 1, alpha: hovering ? 0.55 : 0.40)
    }
}

/// The shown profile's palette: every sidebar text and fill colour comes from it. Set at
/// the session level (SessionSidebar), and per sidebar for the ones sliding in.
private struct ThemePaletteKey: EnvironmentKey {
    static let defaultValue = ThemePalette.fallback
}

extension EnvironmentValues {
    var themePalette: ThemePalette {
        get { self[ThemePaletteKey.self] }
        set { self[ThemePaletteKey.self] = newValue }
    }
}
