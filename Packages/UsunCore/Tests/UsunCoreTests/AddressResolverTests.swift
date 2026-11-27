import XCTest
@testable import UsunCore

final class AddressResolverTests: XCTestCase {
    private let resolver = AddressResolver(searchEngine: .google)

    private func searchQuery(_ url: URL?) -> String? {
        guard let url, let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        return items.first { $0.name == "q" }?.value
    }

    func testViewSourceURLForWebAndFilePages() {
        XCTAssertEqual(AddressResolver.viewSourceURL(for: "https://example.com/a?b=1")?.absoluteString,
                       "view-source:https://example.com/a?b=1")
        XCTAssertEqual(AddressResolver.viewSourceURL(for: "http://localhost:8080/")?.absoluteString,
                       "view-source:http://localhost:8080/")
        XCTAssertEqual(AddressResolver.viewSourceURL(for: "file:///tmp/smoke.html")?.absoluteString,
                       "view-source:file:///tmp/smoke.html")
    }

    func testNoViewSourceForOtherPages() {
        for url in ["", "about:blank", "view-source:https://example.com/", "data:text/html,hi",
                    "chrome://version", "javascript:alert(1)", "not a url"] {
            XCTAssertNil(AddressResolver.viewSourceURL(for: url), url)
        }
    }

    func testFullURLIsKept() {
        XCTAssertEqual(resolver.resolve("https://example.com/a?b=1")?.absoluteString, "https://example.com/a?b=1")
    }

    func testBareDomainGetsHTTPS() {
        XCTAssertEqual(resolver.resolve("example.com")?.absoluteString, "https://example.com")
    }

    func testDomainWithPathAndQuery() {
        XCTAssertEqual(resolver.resolve("sub.example.co.uk/path?q=1")?.absoluteString,
                       "https://sub.example.co.uk/path?q=1")
    }

    func testLocalhostGetsHTTP() {
        XCTAssertEqual(resolver.resolve("localhost:3000")?.absoluteString, "http://localhost:3000")
    }

    func testIPv4GetsHTTP() {
        XCTAssertEqual(resolver.resolve("192.168.1.10/admin")?.absoluteString, "http://192.168.1.10/admin")
    }

    func testWhitespaceIsTrimmed() {
        XCTAssertEqual(resolver.resolve("  example.com \n")?.absoluteString, "https://example.com")
    }

    func testWordsBecomeSearch() {
        let url = resolver.resolve("hello world")
        XCTAssertEqual(url?.host, "www.google.com")
        XCTAssertEqual(url?.path, "/search")
        XCTAssertEqual(searchQuery(url), "hello world")
    }

    func testSingleWordBecomesSearch() {
        XCTAssertEqual(searchQuery(resolver.resolve("swift")), "swift")
    }

    func testNumberWithDotIsSearchNotHost() {
        XCTAssertEqual(searchQuery(resolver.resolve("1.5")), "1.5")
    }

    func testEmptyInputIsNil() {
        XCTAssertNil(resolver.resolve("   "))
    }

    func testAboutAndFileSchemes() {
        XCTAssertEqual(resolver.resolve("about:blank")?.absoluteString, "about:blank")
        XCTAssertEqual(resolver.resolve("file:///tmp/a.html")?.absoluteString, "file:///tmp/a.html")
    }

    func testOtherSearchEngines() {
        let ddg = AddressResolver(searchEngine: .duckDuckGo).resolve("cats")
        XCTAssertEqual(ddg?.host, "duckduckgo.com")
        XCTAssertEqual(searchQuery(ddg), "cats")
        let brave = AddressResolver(searchEngine: .brave).resolve("cats")
        XCTAssertEqual(brave?.host, "search.brave.com")
        XCTAssertEqual(searchQuery(brave), "cats")
    }

    func testPlusIsEncodedInSearch() {
        let url = resolver.resolve("c++ tutorial")
        XCTAssertEqual(url?.absoluteString, "https://www.google.com/search?q=c%2B%2B%20tutorial")
        XCTAssertEqual(searchQuery(url), "c++ tutorial")
    }

    func testUnicodeHostBecomesPunycode() {
        XCTAssertEqual(resolver.resolve("münchen.de")?.host, "xn--mnchen-3ya.de")
    }

    func testHostlessHTTPGoesToSearch() {
        for input in ["http:", "http://", "https:/x"] {
            let url = resolver.resolve(input)
            XCTAssertEqual(url?.host, "www.google.com", input)
            XCTAssertEqual(searchQuery(url), input, input)
        }
        XCTAssertEqual(resolver.resolve("HTTPS://Example.com/a")?.absoluteString, "HTTPS://Example.com/a")
    }

    func testJavaScriptSchemeIsNeverReturned() {
        for input in ["javascript:alert(1)", "JavaScript:alert(1)"] {
            let url = resolver.resolve(input)
            XCTAssertEqual(url?.host, "www.google.com", input)
            XCTAssertEqual(url?.scheme, "https", input)
        }
    }
}
