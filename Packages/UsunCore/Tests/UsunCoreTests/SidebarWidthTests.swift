import XCTest
@testable import UsunCore

final class SidebarWidthTests: XCTestCase {
    func testClampsToTheAllowedRange() {
        XCTAssertEqual(SidebarWidth.clamp(100), SidebarWidth.minimum)
        XCTAssertEqual(SidebarWidth.clamp(300), 300)
        XCTAssertEqual(SidebarWidth.clamp(900), SidebarWidth.maximum)
        XCTAssertEqual(SidebarWidth.clamp(300.6), 301, "whole points, so the edge doesn't blur")
    }

    func testSavedValueIsReadBackOrTheDefault() {
        XCTAssertEqual(SidebarWidth.parse(nil), SidebarWidth.standard)
        XCTAssertEqual(SidebarWidth.parse("garbage"), SidebarWidth.standard)
        XCTAssertEqual(SidebarWidth.parse("320"), 320)
        XCTAssertEqual(SidebarWidth.parse("5000"), SidebarWidth.maximum)
        XCTAssertEqual(SidebarWidth.format(320), "320")
    }
}
