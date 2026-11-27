import XCTest
@testable import UsunCore

final class DevToolsLayoutTests: XCTestCase {
    func testDefaultsDockRight() {
        let layout = DevToolsLayout()
        XCTAssertEqual(layout.dock, .right)
        XCTAssertEqual(layout.lastDockedSide, .right)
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

    func testSettingsRoundTrip() {
        var layout = DevToolsLayout()
        layout.choose(.bottom)
        layout.choose(.undocked)
        let stored = layout.settings
        XCTAssertEqual(stored[SettingKey.devToolsDock], "undocked")
        XCTAssertEqual(stored[SettingKey.devToolsLastDockedSide], "bottom")
        XCTAssertEqual(stored.count, 2)
        XCTAssertEqual(DevToolsLayout(settings: { stored[$0] }), layout)
    }

    func testUnreadableSettingsKeepDefaults() {
        let stored = [
            SettingKey.devToolsDock: "sideways",
            SettingKey.devToolsLastDockedSide: "undocked",
        ]
        XCTAssertEqual(DevToolsLayout(settings: { stored[$0] }), DevToolsLayout())
    }
}
