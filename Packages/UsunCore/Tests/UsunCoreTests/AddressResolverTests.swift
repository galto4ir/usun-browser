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

    func testSpaceAfterTheSchemeColonIsASearch() {
        for input in ["data: science jobs", "about: the war", "file: how to zip", "mailto: a@b.c please",
                      "http: //example.com"] {
            XCTAssertEqual(searchQuery(resolver.resolve(input)), input, input)
        }
    }

    func testWebHostWithASpaceIsASearch() {
        for input in ["http://foo bar", "https://example .com/a"] {
            XCTAssertEqual(searchQuery(resolver.resolve(input)), input, input)
        }
        // A space in the path is still part of the address.
        XCTAssertEqual(resolver.resolve("https://example.com/a b")?.absoluteString, "https://example.com/a%20b")
    }

    func testJavaScriptSchemeIsNeverReturned() {
        for input in ["javascript:alert(1)", "JavaScript:alert(1)"] {
            let url = resolver.resolve(input)
            XCTAssertEqual(url?.host, "www.google.com", input)
            XCTAssertEqual(url?.scheme, "https", input)
        }
    }

    func testUnknownTLDBecomesSearch() {
        XCTAssertEqual(searchQuery(resolver.resolve("node.js")), "node.js")
        XCTAssertEqual(searchQuery(resolver.resolve("index.html")), "index.html")
    }

    func testRealTLDsAreAddresses() {
        for host in ["example.io", "usun.dev", "nic.mn", "shop.app"] {
            XCTAssertEqual(resolver.resolve(host)?.absoluteString, "https://" + host, host)
        }
    }

    func testInternationalTLDIsCheckedInPunycode() {
        let url = resolver.resolve("монгол.мон")
        XCTAssertEqual(url?.scheme, "https")
        XCTAssertEqual(url?.host?.hasSuffix(".xn--l1acc"), true, url?.host ?? "nil")
    }

    func testSpecialUseNamesAreAddresses() {
        XCTAssertEqual(resolver.resolve("printer.local")?.absoluteString, "https://printer.local")
        XCTAssertEqual(resolver.resolve("isolation.usun.test/")?.absoluteString, "https://isolation.usun.test/")
    }

    func testIPv6GetsHTTP() {
        XCTAssertEqual(resolver.resolve("[::1]:8080")?.absoluteString, "http://[::1]:8080")
        XCTAssertEqual(resolver.resolve("[2001:db8::1]/x")?.absoluteString, "http://[2001:db8::1]/x")
        XCTAssertEqual(searchQuery(resolver.resolve("[nothex]")), "[nothex]")
    }

    func testTrailingDotIsKept() {
        XCTAssertEqual(resolver.resolve("example.com.")?.absoluteString, "https://example.com.")
    }

    func testSingleLabelWithPortGetsHTTP() {
        XCTAssertEqual(resolver.resolve("intranet:8080")?.absoluteString, "http://intranet:8080")
        XCTAssertEqual(resolver.resolve("intranet:8080/wiki")?.absoluteString, "http://intranet:8080/wiki")
        XCTAssertEqual(searchQuery(resolver.resolve("intranet")), "intranet")
        XCTAssertEqual(searchQuery(resolver.resolve("foo:bar")), "foo:bar")
        XCTAssertEqual(searchQuery(resolver.resolve("intranet:99999")), "intranet:99999")
    }

    func testSpacesAfterTheHostArePartOfThePath() {
        XCTAssertEqual(resolver.resolve("example.com/a b")?.absoluteString, "https://example.com/a%20b")
        XCTAssertEqual(searchQuery(resolver.resolve("example.com is nice")), "example.com is nice")
    }

    func testAbsolutePathBecomesFileURL() {
        XCTAssertEqual(resolver.resolve("/Users/usun/a b.html")?.absoluteString, "file:///Users/usun/a%20b.html")
    }

    func testViewSourceOfATypedAddress() {
        XCTAssertEqual(resolver.resolve("view-source:example.com")?.absoluteString, "view-source:https://example.com")
        XCTAssertEqual(resolver.resolve("view-source:https://a.com/x")?.absoluteString, "view-source:https://a.com/x")
        XCTAssertEqual(resolver.resolve("view-source:javascript:alert(1)")?.host, "www.google.com")
        XCTAssertEqual(resolver.resolve("view-source:hello world")?.host, "www.google.com")
    }

    func testMailto() {
        XCTAssertEqual(resolver.resolve("mailto:hi@usun.dev")?.absoluteString, "mailto:hi@usun.dev")
        XCTAssertEqual(resolver.resolve("mailto:")?.host, "www.google.com")
    }

    func testEmailAddressWithoutSchemeIsSearch() {
        XCTAssertEqual(searchQuery(resolver.resolve("hi@usun.dev")), "hi@usun.dev")
    }

    func testCredentialsInAddressAreNeverSearched() {
        XCTAssertEqual(resolver.resolve("user:pass@example.com")?.absoluteString, "https://user:pass@example.com")
        XCTAssertEqual(resolver.resolve("admin:pw@192.168.1.1")?.absoluteString, "http://admin:pw@192.168.1.1")
        XCTAssertEqual(resolver.resolve("admin:pw@localhost:8080/x")?.absoluteString,
                       "http://admin:pw@localhost:8080/x")
        XCTAssertEqual(resolver.resolve("a:p@ss@example.com")?.host, "example.com")
    }

    func testCredentialsWithoutAValidHostAreNeverSearched() {
        // A password must never reach a search engine: no URL at all.
        XCTAssertNil(resolver.resolve("user:pass@node.js"))
        XCTAssertNil(resolver.resolve("user:pass@"))
        XCTAssertNil(resolver.resolve("admin:hunter2@nowhere"))
        XCTAssertNil(resolver.resolve("https://user:pw@"))
        XCTAssertNil(resolver.resolve("http://admin:pw@ /x"))
        XCTAssertFalse(resolver.isAddress("user:pass@node.js"))
        // Ordinary text with a colon and an @ further on is still a search.
        XCTAssertEqual(searchQuery(resolver.resolve("time: 10 @ home")), "time: 10 @ home")
        XCTAssertEqual(searchQuery(resolver.resolve("user@example.com")), "user@example.com")
    }

    func testIsAddress() {
        XCTAssertTrue(resolver.isAddress("example.com"))
        XCTAssertTrue(resolver.isAddress(" localhost:3000 "))
        XCTAssertFalse(resolver.isAddress("hello world"))
        XCTAssertFalse(resolver.isAddress("node.js"))
        XCTAssertFalse(resolver.isAddress("   "))
    }
}
