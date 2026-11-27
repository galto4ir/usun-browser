import XCTest
@testable import UsunCore

final class SearchEngineTests: XCTestCase {
    func testDisplayNames() {
        XCTAssertEqual(SearchEngine.allCases.map(\.displayName), ["Google", "DuckDuckGo", "Brave Search"])
    }

    func testSavedSetting() {
        XCTAssertEqual(SearchEngine(setting: "duckDuckGo"), .duckDuckGo)
        XCTAssertEqual(SearchEngine(setting: "brave"), .brave)
        XCTAssertEqual(SearchEngine(setting: nil), .google, "Google by default (spec §6.4)")
        XCTAssertEqual(SearchEngine(setting: "altavista"), .google)
        XCTAssertEqual(SettingKey.searchEngine, "searchEngine")
    }
}
