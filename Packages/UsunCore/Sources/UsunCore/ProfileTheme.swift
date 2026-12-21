import Foundation

/// The content drawn over a profile's colour: dark text on a light sidebar (`light`), or
/// light text on a dark one (`dark`).
public enum ThemeAppearance: String, Sendable, CaseIterable {
    case light
    case dark
}

/// An sRGB colour with components from 0 to 1.
public struct ThemeColor: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// "#rrggbb" or "rrggbb" (any case, surrounding spaces ignored), or nil.
    public init?(hex: String) {
        guard let value = ProfilePalette.rgb(fromHex: hex) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    /// "#rrggbb", lowercase, each component rounded to the nearest byte (alpha is dropped).
    public var hex: String {
        func byte(_ value: Double) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", byte(red), byte(green), byte(blue))
    }

    /// The same colour with another alpha.
    public func withAlpha(_ alpha: Double) -> ThemeColor {
        ThemeColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    /// `a` moved towards `b` by `amount` (0 is `a`, 1 is `b`), component by component.
    public static func mix(_ a: ThemeColor, _ b: ThemeColor, _ amount: Double) -> ThemeColor {
        let t = min(max(amount, 0), 1)
        return ThemeColor(
            red: a.red + (b.red - a.red) * t,
            green: a.green + (b.green - a.green) * t,
            blue: a.blue + (b.blue - a.blue) * t,
            alpha: a.alpha + (b.alpha - a.alpha) * t
        )
    }

    /// WCAG relative luminance (alpha is ignored).
    public var luminance: Double {
        func linear(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// The WCAG contrast ratio between two opaque colours, from 1 to 21.
    public static func contrast(_ a: ThemeColor, _ b: ThemeColor) -> Double {
        let (la, lb) = (a.luminance, b.luminance)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}

/// The colours the sidebar and window frame are drawn with, worked out from a profile's
/// colour and theme by `ProfileTheme.palette(color:)`.
public struct ThemePalette: Equatable, Sendable {
    /// Opaque; drawn at `backgroundOpacity` over the window's vibrancy.
    public var background: ThemeColor
    public var primaryText: ThemeColor
    /// The primary text at 62%.
    public var secondaryText: ThemeColor
    /// The primary text at 40%.
    public var tertiaryText: ThemeColor
    /// The selected row's pill.
    public var selection: ThemeColor
    /// A hovered row: the selection at half its alpha.
    public var hover: ThemeColor
    /// True when the text is white (it may differ from the appearance when the colour
    /// needs the other text for contrast).
    public var hasLightText: Bool
    /// How opaque the background is drawn over the vibrancy, so the desktop shows a little.
    public var backgroundOpacity: Double
    /// How opaque the grain is drawn.
    public var grainOpacity: Double

    public init(
        background: ThemeColor, primaryText: ThemeColor, secondaryText: ThemeColor, tertiaryText: ThemeColor,
        selection: ThemeColor, hover: ThemeColor, hasLightText: Bool, backgroundOpacity: Double, grainOpacity: Double
    ) {
        self.background = background
        self.primaryText = primaryText
        self.secondaryText = secondaryText
        self.tertiaryText = tertiaryText
        self.selection = selection
        self.hover = hover
        self.hasLightText = hasLightText
        self.backgroundOpacity = backgroundOpacity
        self.grainOpacity = grainOpacity
    }
}

/// How a profile's colour is shown: the appearance of the content over it, how much of the
/// colour shows (`intensity`), how much grain (`grain`) and how much of the desktop shows
/// through, blurred (`glass`), all from 0 to 1.
public struct ProfileTheme: Equatable, Sendable {
    public var appearance: ThemeAppearance
    public var intensity: Double
    public var grain: Double
    public var glass: Double

    /// The glass the window had before it could be set (its background at 88%).
    public static let standardGlass = 0.16

    public init(appearance: ThemeAppearance, intensity: Double, grain: Double, glass: Double = standardGlass) {
        self.appearance = appearance
        self.intensity = intensity
        self.grain = grain
        self.glass = glass
    }

    /// How opaque the background is drawn over the window's blur: 1 with no glass, down to
    /// 0.25 with full glass (the desktop shows through clearly, still blurred).
    public static func backgroundOpacity(glass: Double) -> Double {
        1 - min(max(glass, 0), 1) * 0.75
    }

    /// For a profile created in the app or by an import without a theme: full glass.
    public static let newProfile = ProfileTheme(appearance: .dark, intensity: 0.5, grain: 0.3, glass: 1)
    /// For the first profile of a new install: dark, a light tint, no grain, full glass.
    public static let firstProfile = ProfileTheme(appearance: .dark, intensity: 0.25, grain: 0, glass: 1)
    /// For the first profile and for profiles that existed before themes (schema v4):
    /// close to the navy look they had.
    public static let existingProfile = ProfileTheme(appearance: .dark, intensity: 0.25, grain: 0.3)

    static let lightBase = ThemeColor(red: 0xF4 / 255.0, green: 0xF4 / 255.0, blue: 0xF6 / 255.0)
    static let darkBase = ThemeColor(red: 0x16 / 255.0, green: 0x16 / 255.0, blue: 0x1C / 255.0)
    static let darkText = ThemeColor(red: 0x1A / 255.0, green: 0x1A / 255.0, blue: 0x1F / 255.0)
    static let lightText = ThemeColor(red: 1, green: 1, blue: 1)
    static let minimumContrast = 4.5

    /// The sidebar colours for `color` ("#rrggbb"; anything else shows the plain base).
    ///
    /// The background mixes the base (#F4F4F6 light, #16161C dark) with the colour by
    /// intensity × 0.55 (light) or × 0.85 (dark). The text is #1A1A1F (light) or white
    /// (dark), switched to the other one when its contrast with the background is under
    /// 4.5:1. For the few mid-tone backgrounds where neither text reaches 4.5:1, the
    /// background is moved away from the better text (lightened under dark text, darkened
    /// under white text) until it does, so the text is always readable.
    public func palette(color: String) -> ThemePalette {
        let intensity = min(max(self.intensity, 0), 1)
        let grain = min(max(self.grain, 0), 1)
        let base = appearance == .light ? Self.lightBase : Self.darkBase
        let weight = appearance == .light ? 0.55 : 0.85
        var background = ThemeColor.mix(base, ThemeColor(hex: color) ?? base, intensity * weight)

        var text = appearance == .light ? Self.darkText : Self.lightText
        if ThemeColor.contrast(text, background) < Self.minimumContrast {
            let other = text == Self.darkText ? Self.lightText : Self.darkText
            if ThemeColor.contrast(other, background) > ThemeColor.contrast(text, background) {
                text = other
            }
        }
        if ThemeColor.contrast(text, background) < Self.minimumContrast {
            let away = text == Self.darkText ? ThemeColor(red: 1, green: 1, blue: 1) : ThemeColor(red: 0, green: 0, blue: 0)
            let start = background
            var step = 1
            while ThemeColor.contrast(text, background) < Self.minimumContrast && step <= 50 {
                background = ThemeColor.mix(start, away, Double(step) / 50)
                step += 1
            }
        }

        let selection = Self.selection(text: text, background: background)
        return ThemePalette(
            background: background,
            primaryText: text,
            secondaryText: text.withAlpha(0.62),
            tertiaryText: text.withAlpha(0.40),
            selection: selection,
            hover: selection.withAlpha(selection.alpha / 2),
            hasLightText: text == Self.lightText,
            backgroundOpacity: Self.backgroundOpacity(glass: glass),
            grainOpacity: grain * 0.25
        )
    }

    /// The selection pill for the text actually drawn (which may differ from the
    /// appearance): white at 45% under dark text, white at 16% under white text. Lightening
    /// only helps dark text; under white text, where a white pill would take the text
    /// below 4.5:1 (backgrounds just dark enough for it), the pill is black at 12% instead.
    static func selection(text: ThemeColor, background: ThemeColor) -> ThemeColor {
        guard text == lightText else { return ThemeColor(red: 1, green: 1, blue: 1, alpha: 0.45) }
        let white = ThemeColor(red: 1, green: 1, blue: 1, alpha: 0.16)
        let under = ThemeColor.mix(background, white.withAlpha(1), white.alpha)
        if ThemeColor.contrast(text, under) >= minimumContrast { return white }
        return ThemeColor(red: 0, green: 0, blue: 0, alpha: 0.12)
    }
}
