import XCTest
@testable import UsunCore

final class DevToolsLayoutTests: XCTestCase {
    func testDefaultsDockRight() {
        let layout = DevToolsLayout()
        XCTAssertEqual(layout.dock, .right)
        XCTAssertEqual(layout.lastDockedSide, .right)
        XCTAssertEqual(layout.size(for: .bottom), 320)
    }

    func testChooseRemembersLastDockedSide() {
        var layout = DevToolsLayout()
        layout.choose(.bottom)
        layout.choose(.undocked)
        XCTAssertEqual(layout.dock, .undocked)
        XCTAssertEqual(layout.lastDockedSide, .bottom)
    }

    func testToggleGoesBetweenWindowAndLastDockedSide() {
        var layout = DevToolsLayout()
        layout.choose(.left)
        XCTAssertEqual(layout.toggled(from: .left), .undocked)
        XCTAssertEqual(layout.toggled(from: .bottom), .undocked)
        XCTAssertEqual(layout.toggled(from: .undocked), .left)
    }

    func testClampKeepsMinimums() {
        // Wide enough: the request, within DevTools' minimum and the page's.
        XCTAssertEqual(DevToolsLayout.clamp(500, side: .right, available: 1200), 500)
        XCTAssertEqual(DevToolsLayout.clamp(10, side: .right, available: 1200), 240)
        XCTAssertEqual(DevToolsLayout.clamp(1150, side: .left, available: 1200), 1000)
        XCTAssertEqual(DevToolsLayout.clamp(10, side: .bottom, available: 800), 140)
        XCTAssertEqual(DevToolsLayout.clamp(790, side: .bottom, available: 800), 680)
        // Too small for both minimums: they share the space.
        XCTAssertEqual(DevToolsLayout.clamp(500, side: .right, available: 220), 120)
        XCTAssertEqual(DevToolsLayout.clamp(500, side: .right, available: 0), 0)
    }

    func testSettingsRoundTrip() {
        var layout = DevToolsLayout()
        layout.choose(.bottom)
        layout.choose(.undocked)
        layout.sizes[.bottom] = 333
        let stored = layout.settings
        XCTAssertEqual(stored[SettingKey.devToolsDock], "undocked")
        XCTAssertEqual(stored["devTools.size.bottom"], "333")
        XCTAssertEqual(DevToolsLayout(settings: { stored[$0] }), layout)
    }

    func testUnreadableSettingsKeepDefaults() {
        let stored = [
            SettingKey.devToolsDock: "sideways",
            SettingKey.devToolsLastDockedSide: "undocked",
            "devTools.size.right": "-5",
            "devTools.size.left": "wide",
        ]
        XCTAssertEqual(DevToolsLayout(settings: { stored[$0] }), DevToolsLayout())
    }
}
