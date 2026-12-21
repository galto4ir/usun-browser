import XCTest
@testable import UsunCore

final class ProfileThemeTests: XCTestCase {
    private func assertColor(
        _ color: ThemeColor, _ red: Double, _ green: Double, _ blue: Double, alpha: Double = 1,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(color.red, red / 255, accuracy: 0.0001, "red", file: file, line: line)
        XCTAssertEqual(color.green, green / 255, accuracy: 0.0001, "green", file: file, line: line)
        XCTAssertEqual(color.blue, blue / 255, accuracy: 0.0001, "blue", file: file, line: line)
        XCTAssertEqual(color.alpha, alpha, accuracy: 0.0001, "alpha", file: file, line: line)
    }

    func testDefaults() {
        XCTAssertEqual(ProfileTheme.newProfile, ProfileTheme(appearance: .dark, intensity: 0.5, grain: 0.3, glass: 1),
                       "new profiles start with full glass")
        XCTAssertEqual(ProfileTheme.existingProfile, ProfileTheme(appearance: .dark, intensity: 0.25, grain: 0.3))
        let record = ProfileRecord(id: "p-00000new", name: "New", icon: "⚡", color: "#00c2ff", position: 1)
        XCTAssertEqual(record.theme, .newProfile, "a new profile gets the new-profile defaults")
        XCTAssertEqual(ProfileRecord.firstProfile.theme, ProfileTheme(appearance: .dark, intensity: 0.25, grain: 0, glass: 1),
                       "the first profile: dark, a light tint, no grain, full glass")
    }

    func testThemeIsReadAndWrittenThroughTheRecordFields() {
        var record = ProfileRecord(id: "p-00000new", name: "New", icon: "⚡", color: "#00c2ff", position: 1)
        record.theme = ProfileTheme(appearance: .light, intensity: 0.9, grain: 0.1)
        XCTAssertEqual(record.appearance, .light)
        XCTAssertEqual(record.intensity, 0.9)
        XCTAssertEqual(record.grain, 0.1)
    }

    func testHexParsing() {
        XCTAssertEqual(ThemeColor(hex: "#00c2ff"), ThemeColor(red: 0, green: 194.0 / 255, blue: 1))
        XCTAssertEqual(ThemeColor(hex: "00C2FF"), ThemeColor(red: 0, green: 194.0 / 255, blue: 1))
        XCTAssertEqual(ThemeColor(hex: " #ffffff "), ThemeColor(red: 1, green: 1, blue: 1))
        XCTAssertNil(ThemeColor(hex: "#fff"))
        XCTAssertNil(ThemeColor(hex: "#gggggg"))
        XCTAssertNil(ThemeColor(hex: ""))
        XCTAssertEqual(ThemeColor(hex: "#00c2ff")?.hex, "#00c2ff")
        XCTAssertEqual(ThemeColor(red: 0.5, green: 0, blue: 1).hex, "#8000ff", "rounds to the nearest byte")
    }

    func testLightPalette() {
        let theme = { (intensity: Double) in ProfileTheme(appearance: .light, intensity: intensity, grain: 0.3) }

        let none = theme(0).palette(color: "#00c2ff")
        assertColor(none.background, 244, 244, 246)
        assertColor(none.primaryText, 0x1A, 0x1A, 0x1F)
        assertColor(none.secondaryText, 0x1A, 0x1A, 0x1F, alpha: 0.62)
        assertColor(none.tertiaryText, 0x1A, 0x1A, 0x1F, alpha: 0.40)
        assertColor(none.selection, 255, 255, 255, alpha: 0.45)
        assertColor(none.hover, 255, 255, 255, alpha: 0.225)
        XCTAssertFalse(none.hasLightText)

        // mix(base, color, 0.5 × 0.55)
        let half = theme(0.5).palette(color: "#00c2ff")
        assertColor(half.background, 244 * 0.725, 244 * 0.725 + 194 * 0.275, 246 * 0.725 + 255 * 0.275)

        let full = theme(1).palette(color: "#00c2ff")
        assertColor(full.background, 244 * 0.45, 244 * 0.45 + 194 * 0.55, 246 * 0.45 + 255 * 0.55)
        XCTAssertFalse(full.hasLightText)
    }

    func testDarkPalette() {
        let theme = { (intensity: Double) in ProfileTheme(appearance: .dark, intensity: intensity, grain: 0.3) }

        let none = theme(0).palette(color: "#00c2ff")
        assertColor(none.background, 0x16, 0x16, 0x1C)
        assertColor(none.primaryText, 255, 255, 255)
        assertColor(none.secondaryText, 255, 255, 255, alpha: 0.62)
        assertColor(none.selection, 255, 255, 255, alpha: 0.16)
        assertColor(none.hover, 255, 255, 255, alpha: 0.08)
        XCTAssertTrue(none.hasLightText)

        // mix(base, color, 0.5 × 0.85)
        let half = theme(0.5).palette(color: "#00c2ff")
        assertColor(half.background, 22 * 0.575, 22 * 0.575 + 194 * 0.425, 28 * 0.575 + 255 * 0.425)
        XCTAssertTrue(half.hasLightText)

        // Astral Blue at full intensity is too bright for white text, so the text turns dark.
        let full = theme(1).palette(color: "#00c2ff")
        assertColor(full.background, 22 * 0.15, 22 * 0.15 + 194 * 0.85, 28 * 0.15 + 255 * 0.85)
        assertColor(full.primaryText, 0x1A, 0x1A, 0x1F)
        XCTAssertFalse(full.hasLightText)
        // The pill follows the text drawn, not the appearance: dark text gets the light pill.
        assertColor(full.selection, 255, 255, 255, alpha: 0.45)
        assertColor(full.hover, 255, 255, 255, alpha: 0.225)
    }

    func testTheSelectionFollowsTheTextDrawn() {
        // A light theme on a colour dark enough for white text gets a pill for white text:
        // here the background is only just dark enough, so a white pill would take the
        // text under 4.5:1 and the pill is black instead.
        let palette = ProfileTheme(appearance: .light, intensity: 1, grain: 0.3).palette(color: "#000000")
        XCTAssertTrue(palette.hasLightText)
        assertColor(palette.selection, 0, 0, 0, alpha: 0.12)
        assertColor(palette.hover, 0, 0, 0, alpha: 0.06)

        // A dark theme with room to spare keeps the white pill.
        let dark = ProfileTheme(appearance: .dark, intensity: 0.5, grain: 0.3).palette(color: "#6366ff")
        XCTAssertTrue(dark.hasLightText)
        assertColor(dark.selection, 255, 255, 255, alpha: 0.16)
    }

    func testVibrancyOpacities() {
        let palette = ProfileTheme(appearance: .dark, intensity: 0.5, grain: 0.4).palette(color: "#6366ff")
        XCTAssertEqual(palette.backgroundOpacity, 0.88)
        XCTAssertEqual(palette.grainOpacity, 0.1, accuracy: 0.0001)
    }

    func testOutOfRangeValuesAreClampedAndABadColorShowsTheBase() {
        let high = ProfileTheme(appearance: .dark, intensity: 7, grain: 3).palette(color: "#00c2ff")
        XCTAssertEqual(high, ProfileTheme(appearance: .dark, intensity: 1, grain: 1).palette(color: "#00c2ff"))
        let bad = ProfileTheme(appearance: .dark, intensity: 1, grain: 0.3).palette(color: "not a color")
        assertColor(bad.background, 0x16, 0x16, 0x1C)
    }

    func testTextContrastIsNeverBelowFourAndAHalf() {
        var generator = SplitMix64(seed: 0x5EED)
        // Grey that sits between the two text colours, the hardest case, then random colours.
        var colors = ["#191919", "#7a7a7a", "#808080", "#000000", "#ffffff"]
        for _ in 0..<195 {
            let value = generator.next() & 0xFF_FFFF
            colors.append("#" + String(format: "%06x", value))
        }
        XCTAssertEqual(colors.count, 200)
        for color in colors {
            for appearance in [ThemeAppearance.light, .dark] {
                for intensity in [0, 0.25, 0.5, 0.75, 1.0] {
                    let palette = ProfileTheme(appearance: appearance, intensity: intensity, grain: 0.3)
                        .palette(color: color)
                    let ratio = ThemeColor.contrast(palette.primaryText, palette.background)
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(color) \(appearance) \(intensity)")
                    // On the selection pill and a hovered row too (drawn over the background).
                    for pill in [palette.selection, palette.hover] {
                        let under = ThemeColor.mix(palette.background, pill.withAlpha(1), pill.alpha)
                        XCTAssertGreaterThanOrEqual(ThemeColor.contrast(palette.primaryText, under), 4.5,
                                                    "\(color) \(appearance) \(intensity) on \(pill)")
                    }
                }
            }
        }
    }

    func testContrastRatio() {
        let black = ThemeColor(red: 0, green: 0, blue: 0)
        let white = ThemeColor(red: 1, green: 1, blue: 1)
        XCTAssertEqual(ThemeColor.contrast(black, white), 21, accuracy: 0.001)
        XCTAssertEqual(ThemeColor.contrast(white, black), 21, accuracy: 0.001)
        XCTAssertEqual(ThemeColor.contrast(white, white), 1, accuracy: 0.001)
    }

    func testAppearanceRawValues() {
        XCTAssertEqual(ThemeAppearance(rawValue: "light"), .light)
        XCTAssertEqual(ThemeAppearance(rawValue: "dark"), .dark)
        XCTAssertNil(ThemeAppearance(rawValue: "sepia"))
    }
}

/// A small seeded generator, so the property test checks the same colours every run.
struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
