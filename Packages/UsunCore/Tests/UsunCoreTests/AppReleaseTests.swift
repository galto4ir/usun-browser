import XCTest
@testable import UsunCore

final class AppReleaseTests: XCTestCase {
    func testVersionsCompareByNumber() throws {
        func v(_ text: String) throws -> AppVersion { try XCTUnwrap(AppVersion(text)) }
        XCTAssertLessThan(try v("0.2.0"), try v("0.3.0"))
        XCTAssertLessThan(try v("0.9.0"), try v("0.10.0"))
        XCTAssertLessThan(try v("0.2.0"), try v("v0.2.1"))
        XCTAssertLessThan(try v("0.9.9"), try v("1.0"))
        XCTAssertEqual(try v("v0.2.0"), try v("0.2"))
        XCTAssertEqual(try v("v0.2").description, "0.2.0")
    }

    func testWhatIsNoVersion() {
        for bad in ["", "v", "beta", "0.3.0-beta", "1..2", "-1.0", "1.2.3.4.5"] { XCTAssertNil(AppVersion(bad), bad) }
    }

    private func release(tag: String, page: String) -> AppRelease? {
        AppRelease(json: Data(#"{"tag_name": "\#(tag)", "html_url": "\#(page)", "draft": false}"#.utf8))
    }

    func testReadsARelease() throws {
        let page = "https://github.com/galto4ir/usun-browser/releases/tag/v0.3.0"
        let release = try XCTUnwrap(release(tag: "v0.3.0", page: page))
        XCTAssertEqual(release.version.description, "0.3.0")
        XCTAssertEqual(release.page.absoluteString, page)
    }

    func testRefusesAnythingElse() {
        XCTAssertNil(release(tag: "v0.3.0", page: "https://example.com/releases/tag/v0.3.0"))
        XCTAssertNil(release(tag: "nightly", page: "https://github.com/galto4ir/usun-browser/releases/tag/nightly"))
        XCTAssertNil(AppRelease(json: Data(#"{"message": "API rate limit exceeded"}"#.utf8)))
        XCTAssertNil(AppRelease(json: Data()))
    }
}
