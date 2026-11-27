import XCTest
@testable import UsunCore

final class URLCredentialsTests: XCTestCase {
    func testCredentialsAreRemoved() {
        XCTAssertEqual(URLCredentials.removed(from: "https://user:pass@example.com/a?b=1#c"), "https://example.com/a?b=1#c")
        XCTAssertEqual(URLCredentials.removed(from: "http://admin@192.168.1.1:8080/"), "http://192.168.1.1:8080/")
        XCTAssertEqual(URLCredentials.removed(from: "https://a:p%40ss@example.com"), "https://example.com")
    }

    func testURLsWithoutCredentialsAreUnchanged() {
        for url in ["https://example.com/a%20b?q=a@b", "file:///tmp/a.html", "about:blank", "mailto:a@b.c", "not a url"] {
            XCTAssertEqual(URLCredentials.removed(from: url), url, url)
        }
    }
}
