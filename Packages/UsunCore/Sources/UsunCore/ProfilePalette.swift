import Foundation

/// Profile colors and icons. Colors are brand-first (USUN brand guidelines §03, spec §5):
/// Astral Blue, Cosmic Violet and Nebula Purple, then muted companions so profiles stay
/// easy to tell apart. The emoji icons are Usun Terminal's (src/main.ts ICONS).
public enum ProfilePalette {
    public static let colors = [
        "#00c2ff", "#6366ff", "#8b5cf6", "#2dd4bf", "#4ade80", "#f5a524", "#fb7185", "#a1a9bc",
    ]
    public static let icons = [
        "⚡", "🪐", "🔥", "💰", "🌸", "🧪", "🛠", "🎮", "🚀", "🌙", "🐳", "📦", "🧠", "🎨", "🏠", "💼",
    ]

    /// Icon and color for a new profile: the first ones no profile uses yet. Once every
    /// one is taken, it cycles through the palette by the number of profiles.
    public static func suggestion(existing: [ProfileRecord]) -> (icon: String, color: String) {
        let usedIcons = Set(existing.map(\.icon))
        let usedColors = Set(existing.map { $0.color.lowercased() })
        let icon = icons.first { !usedIcons.contains($0) } ?? icons[existing.count % icons.count]
        let color = colors.first { !usedColors.contains($0) } ?? colors[existing.count % colors.count]
        return (icon, color)
    }

    /// "#rrggbb" or "rrggbb" as 0xRRGGBB, or nil if it isn't a 6-digit hex color.
    public static func rgb(fromHex hex: String) -> UInt32? {
        var digits = hex.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
        return UInt32(digits, radix: 16)
    }
}
