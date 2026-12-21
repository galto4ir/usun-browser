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

    func testLibraryIsAtLeastTheSidebarAndItsSavedWidth() {
        XCTAssertEqual(SidebarWidth.library(sidebar: 280, saved: 420), 420)
        XCTAssertEqual(SidebarWidth.library(sidebar: 470, saved: 420), 470, "never narrower than the sidebar")
        XCTAssertEqual(SidebarWidth.parseLibrary(nil), SidebarWidth.libraryStandard)
        XCTAssertEqual(SidebarWidth.parseLibrary("100"), SidebarWidth.libraryMinimum)
        XCTAssertEqual(SidebarWidth.parseLibrary("900"), SidebarWidth.libraryMaximum)
        XCTAssertEqual(SidebarWidth.clampLibrary(500.4), 500)
    }
}
