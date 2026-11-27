import AppKit
import XCTest
@testable import UsunCore

final class ProfileIconTests: XCTestCase {
    func testEmojiAndSymbolRoundTrip() {
        XCTAssertEqual(ProfileIcon(stored: "⚡"), .emoji("⚡"))
        XCTAssertEqual(ProfileIcon.emoji("⚡").stored, "⚡")
        XCTAssertEqual(ProfileIcon(stored: "symbol:star.fill"), .symbol("star.fill"))
        XCTAssertEqual(ProfileIcon.symbol("star.fill").stored, "symbol:star.fill")
        XCTAssertEqual(ProfileIcon(stored: ""), .letter)
        XCTAssertEqual(ProfileIcon.letter.stored, "")
        XCTAssertEqual(ProfileIcon(stored: "symbol:"), .letter, "a symbol with no name is no icon")
        for icon in [ProfileIcon.emoji("🪐"), .symbol("globe"), .letter] {
            XCTAssertEqual(ProfileIcon(stored: icon.stored), icon)
        }
    }

    func testTheSymbolListHas64UniqueNames() {
        XCTAssertEqual(ProfileIcon.symbols.count, 64)
        XCTAssertEqual(Set(ProfileIcon.symbols).count, 64)
        XCTAssertEqual(ProfileIcon.symbols.first, "star.fill", "Arc's picker order starts with the star")
    }

    func testEverySymbolExistsInSFSymbols() {
        for name in ProfileIcon.symbols {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
        }
        for name in ProfileIcon.arcNameMapping.values {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
        }
    }

    func testArcMapping() {
        let known: Set<String> = ["square", "square.fill", "globe.americas.fill", "bolt", "terminal"]
        let exists = { (name: String) in known.contains(name) }
        XCTAssertEqual(ProfileIcon.fromArc("square", exists: exists), .symbol("square.fill"), "the filled form first")
        XCTAssertEqual(ProfileIcon.fromArc("terminal", exists: exists), .symbol("terminal"), "else the name itself")
        XCTAssertEqual(ProfileIcon.fromArc("planet", exists: exists), .symbol("globe.americas.fill"))
        XCTAssertNil(ProfileIcon.fromArc("unknown-thing", exists: exists))
        XCTAssertNil(ProfileIcon.fromArc("", exists: { _ in true }))
        XCTAssertNil(ProfileIcon.fromArc("../etc", exists: { _ in true }), "only symbol-shaped names")
    }

    func testArcMappingWithTheRealSymbols() {
        let exists = { (name: String) in NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil }
        XCTAssertEqual(ProfileIcon.fromArc("square", exists: exists), .symbol("square.fill"))
        XCTAssertEqual(ProfileIcon.fromArc("planet", exists: exists), .symbol("globe.americas.fill"))
        XCTAssertNil(ProfileIcon.fromArc("no-such-symbol-anywhere", exists: exists))
    }
}
