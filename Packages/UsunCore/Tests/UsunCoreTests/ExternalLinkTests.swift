import XCTest
@testable import UsunCore

final class ExternalLinkTests: XCTestCase {
    private func url(_ text: String) -> URL { URL(string: text)! }

    func testOtherAppsLinksMayOpen() {
        for link in ["macappstore://apps.apple.com/app/id1", "zoommtg://zoom.us/join", "mailto:a@b.c", "tel:123", "slack://open"] {
            XCTAssertTrue(ExternalLink.mayOpen(url(link)), link)
        }
    }

    func testPagesAndDangerousLinksMayNot() {
        for link in ["https://a.com", "file:///etc/hosts", "JavaScript:alert(1)", "smb://host/x", "x-man-page://ls",
                     "applescript://com.apple.scripteditor", "about:blank", "relative/path", "mk:@x",
                     "local+app://x", "c:/windows", "chrome-extension://abc/x.html", "devtools://devtools"] {
            XCTAssertFalse(ExternalLink.mayOpen(url(link)), link)
        }
    }

    func testOnlySecureSitesAreRemembered() {
        for origin in ["https://zoom.us", "http://localhost:3000", "http://127.0.0.1"] {
            XCTAssertTrue(ExternalLink.mayRemember(origin: origin), origin)
        }
        for origin in ["http://zoom.us", "http://localhost.evil.com", ""] {
            XCTAssertFalse(ExternalLink.mayRemember(origin: origin), origin)
        }
    }

    func testTypedAppLinksAreAddresses() {
        let resolver = AddressResolver()
        XCTAssertEqual(resolver.resolve("macappstore://apps.apple.com/app/id1")?.absoluteString, "macappstore://apps.apple.com/app/id1")
        for search in ["smb://host/x", "what is foo://bar", "foo://", "note: a://b"] {
            XCTAssertEqual(resolver.resolve(search)?.host, "www.google.com", search)
        }
    }

    func testOnlyAClickedEmailLinkOpensWithoutAsking() {
        XCTAssertTrue(ExternalLink.opensWithoutAsking(url("mailto:a@b.c"), userGesture: true))
        XCTAssertFalse(ExternalLink.opensWithoutAsking(url("mailto:a@b.c"), userGesture: false))
        XCTAssertFalse(ExternalLink.opensWithoutAsking(url("macappstore://x"), userGesture: true))
    }
}
