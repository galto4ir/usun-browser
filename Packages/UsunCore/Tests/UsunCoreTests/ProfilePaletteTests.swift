import XCTest
@testable import UsunCore

final class ProfilePaletteTests: XCTestCase {
    private func profile(_ id: String, icon: String, color: String) -> ProfileRecord {
        ProfileRecord(id: id, name: id, icon: icon, color: color, position: 0)
    }

    func testPaletteIsBrandFirst() {
        // USUN brand: Astral Blue, Cosmic Violet, Nebula Purple, then muted companions.
        XCTAssertEqual(ProfilePalette.colors, ["#00c2ff", "#6366ff", "#8b5cf6", "#2dd4bf", "#4ade80", "#f5a524", "#fb7185", "#a1a9bc"])
        XCTAssertEqual(ProfilePalette.icons.count, 16)
        XCTAssertEqual(ProfilePalette.icons.first, "⚡")
        XCTAssertEqual(ProfileRecord.firstProfile.color, "#6366ff", "Cosmic Violet")
    }

    func testSuggestionPicksTheFirstUnusedIconAndColor() {
        XCTAssertEqual(ProfilePalette.suggestion(existing: []).icon, "⚡")
        XCTAssertEqual(ProfilePalette.suggestion(existing: []).color, "#00c2ff")
        let next = ProfilePalette.suggestion(existing: [.firstProfile])
        XCTAssertEqual(next.icon, "🪐")
        XCTAssertEqual(next.color, "#00c2ff")
    }

    func testSuggestionComparesColorsIgnoringCase() {
        let next = ProfilePalette.suggestion(existing: [profile("a", icon: "🔥", color: "#00C2FF")])
        XCTAssertEqual(next.color, "#6366ff")
        XCTAssertEqual(next.icon, "⚡")
    }

    func testSuggestionCyclesOnceEverythingIsUsed() {
        let all = ProfilePalette.colors.enumerated().map { index, color in
            profile("p\(index)", icon: ProfilePalette.icons[index], color: color)
        }
        XCTAssertEqual(ProfilePalette.suggestion(existing: all).color, ProfilePalette.colors[0])
        XCTAssertEqual(ProfilePalette.suggestion(existing: all).icon, ProfilePalette.icons[8])
    }

    func testHexColorsParse() {
        XCTAssertEqual(ProfilePalette.rgb(fromHex: "#00c2ff"), 0x00C2FF)
        XCTAssertEqual(ProfilePalette.rgb(fromHex: "00C2FF"), 0x00C2FF)
        XCTAssertNil(ProfilePalette.rgb(fromHex: "#fff"))
        XCTAssertNil(ProfilePalette.rgb(fromHex: "#zzzzzz"))
    }

    func testNewProfileIDsAreSafeAndUnique() {
        let a = ProfileRecord.newID()
        let b = ProfileRecord.newID()
        XCTAssertTrue(a.hasPrefix("p-"))
        XCTAssertEqual(a.count, 10)
        XCTAssertTrue(AppPaths.isValidProfileID(a))
        XCTAssertNotEqual(a, b)
    }
}
