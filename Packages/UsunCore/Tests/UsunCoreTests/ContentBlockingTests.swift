import XCTest
@testable import UsunCore

final class ContentBlockingTests: XCTestCase {
    func testSiteKey() {
        XCTAssertEqual(ContentBlocking.siteKey(forURL: "https://www.Example.com/a?b"), "example.com")
        XCTAssertEqual(ContentBlocking.siteKey(forURL: "http://news.example.co.uk/"), "news.example.co.uk")
        XCTAssertEqual(ContentBlocking.siteKey(forURL: "https://localhost:3000/"), "localhost")
        XCTAssertNil(ContentBlocking.siteKey(forURL: "file:///tmp/a.html"))
        XCTAssertNil(ContentBlocking.siteKey(forURL: "about:blank"))
        XCTAssertNil(ContentBlocking.siteKey(forURL: ""))
    }

    func testSiteKeyIsPunycodeLikeTheEngine() {
        XCTAssertEqual(ContentBlocking.siteKey(forURL: "https://xn--bcher-kva.de/x"), "xn--bcher-kva.de")
    }

    func testSiteKeyIsNilWhenOnlyWwwIsLeft() {
        XCTAssertNil(ContentBlocking.siteKey(forURL: "https://www./"))
    }

    func testDefaultsToOnWithNoAllowedSites() {
        let blocking = ContentBlocking(settings: { _ in nil })
        XCTAssertTrue(blocking.isEnabled)
        XCTAssertEqual(blocking.allowedSites, [])
    }

    func testReadsAndWritesSettings() {
        var stored: [String: String] = [:]
        var blocking = ContentBlocking(settings: { stored[$0] })
        blocking.isEnabled = false
        blocking.setAllowed(true, site: "example.com")
        blocking.setAllowed(true, site: "news.com")
        blocking.setAllowed(false, site: "news.com")
        for (key, value) in blocking.settings { stored[key] = value }

        XCTAssertEqual(stored[SettingKey.contentBlockingEnabled], "false")
        let reread = ContentBlocking(settings: { stored[$0] })
        XCTAssertFalse(reread.isEnabled)
        XCTAssertEqual(reread.allowedSites, ["example.com"])
        XCTAssertTrue(reread.isAllowed(site: "example.com"))
        XCTAssertFalse(reread.isAllowed(site: "news.com"))
    }

    func testUnreadableSettingsFallBackToDefaults() {
        let blocking = ContentBlocking(settings: { key in
            key == SettingKey.contentBlockingEnabled ? "maybe" : "not json"
        })
        XCTAssertTrue(blocking.isEnabled)
        XCTAssertEqual(blocking.allowedSites, [])
    }
}
