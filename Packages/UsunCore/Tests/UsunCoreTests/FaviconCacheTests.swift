import CryptoKit
import XCTest
@testable import UsunCore

final class FaviconCacheTests: XCTestCase {
    /// The 8-byte PNG signature and a little more: enough for the cache, which only checks the signature.
    private let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52])

    private func makeCache() throws -> (FaviconCache, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent("Favicons", isDirectory: true)
        return (FaviconCache(root: root), root)
    }

    func testWriteAndReadByHost() throws {
        let (cache, root) = try makeCache()
        XCTAssertNil(cache.pngData(forURL: "https://example.com/a", profileID: "personal"))
        XCTAssertTrue(try cache.store(png, forURL: "https://example.com/a?q=1", profileID: "personal"))

        XCTAssertEqual(cache.pngData(forURL: "https://example.com/other/page", profileID: "personal"), png,
                       "one icon per host")
        XCTAssertEqual(cache.pngData(forURL: "http://EXAMPLE.com:8080/", profileID: "personal"), png,
                       "the host, whatever the scheme, port or case")
        XCTAssertNil(cache.pngData(forURL: "https://example.com/", profileID: "p-0000work"), "per profile")

        let name = SHA256.hash(data: Data("example.com".utf8)).map { String(format: "%02x", $0) }.joined() + ".png"
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("personal").appendingPathComponent(name).path
        ))
    }

    func testStoringTheSameIconAgainWritesNothing() throws {
        let (cache, _) = try makeCache()
        XCTAssertTrue(try cache.store(png, forURL: "https://example.com/", profileID: "personal"))
        XCTAssertFalse(try cache.store(png, forURL: "https://example.com/x", profileID: "personal"), "unchanged")
        let changed = png + Data([1, 2, 3])
        XCTAssertTrue(try cache.store(changed, forURL: "https://example.com/", profileID: "personal"))
        XCTAssertEqual(cache.pngData(forURL: "https://example.com/", profileID: "personal"), changed)
    }

    func testWWWIsNotStripped() throws {
        let (cache, _) = try makeCache()
        try cache.store(png, forURL: "https://www.example.com/", profileID: "personal")
        XCTAssertNil(cache.pngData(forURL: "https://example.com/", profileID: "personal"))
        XCTAssertEqual(cache.pngData(forURL: "https://www.example.com/x", profileID: "personal"), png)
    }

    func testAnInvalidPNGIsRefused() throws {
        let (cache, _) = try makeCache()
        XCTAssertFalse(try cache.store(Data("GIF89a not a png".utf8), forURL: "https://example.com/", profileID: "personal"))
        XCTAssertFalse(try cache.store(Data(png.prefix(7)), forURL: "https://example.com/", profileID: "personal"))
        XCTAssertFalse(try cache.store(Data(), forURL: "https://example.com/", profileID: "personal"))
        XCTAssertNil(cache.pngData(forURL: "https://example.com/", profileID: "personal"))
    }

    func testMoreThan64KBIsRefused() throws {
        let (cache, _) = try makeCache()
        let limit = png + Data(count: FaviconCache.maximumSize - png.count)
        XCTAssertTrue(try cache.store(limit, forURL: "https://a.example/", profileID: "personal"), "64 KB is fine")
        let tooBig = limit + Data([0])
        XCTAssertFalse(try cache.store(tooBig, forURL: "https://b.example/", profileID: "personal"))
        XCTAssertNil(cache.pngData(forURL: "https://b.example/", profileID: "personal"))
    }

    func testAnOversizedOrDamagedFileOnDiskIsNotRead() throws {
        let (cache, _) = try makeCache()
        try cache.store(png, forURL: "https://example.com/", profileID: "personal")
        let file = try XCTUnwrap(cache.fileURL(forURL: "https://example.com/", profileID: "personal"))
        try Data("not a png".utf8).write(to: file)
        XCTAssertNil(cache.pngData(forURL: "https://example.com/", profileID: "personal"))
    }

    func testRemoveProfileRemovesItsFolderOnly() throws {
        let (cache, root) = try makeCache()
        try cache.store(png, forURL: "https://example.com/", profileID: "personal")
        try cache.store(png, forURL: "https://example.com/", profileID: "p-0000work")
        try cache.removeProfile("p-0000work")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("p-0000work").path))
        XCTAssertNil(cache.pngData(forURL: "https://example.com/", profileID: "p-0000work"))
        XCTAssertEqual(cache.pngData(forURL: "https://example.com/", profileID: "personal"), png)
        XCTAssertNoThrow(try cache.removeProfile("p-0000work"), "already gone is fine")
        XCTAssertNoThrow(try cache.removeProfile("../escape"), "an invalid id removes nothing")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))
    }

    func testRemoveIconsKeepsOnlyTheGivenHostsOfThatProfile() throws {
        let (cache, root) = try makeCache()
        for url in ["https://kept.example/", "https://gone.example/a", "https://www.kept.example/"] {
            try cache.store(png, forURL: url, profileID: "personal")
        }
        try cache.store(png, forURL: "https://gone.example/", profileID: "p-0000work")
        let stray = root.appendingPathComponent("personal").appendingPathComponent("notes.txt")
        try Data("not an icon".utf8).write(to: stray)

        let removed = try cache.removeIcons(keepingHosts: ["kept.example", "KEPT.example"], profileID: "personal")
        XCTAssertEqual(removed, 2)
        XCTAssertEqual(cache.pngData(forURL: "https://kept.example/x", profileID: "personal"), png)
        XCTAssertNil(cache.pngData(forURL: "https://gone.example/", profileID: "personal"))
        XCTAssertNil(cache.pngData(forURL: "https://www.kept.example/", profileID: "personal"), "www. is another host")
        XCTAssertTrue(FileManager.default.fileExists(atPath: stray.path), "only icon files are removed")
        XCTAssertEqual(cache.pngData(forURL: "https://gone.example/", profileID: "p-0000work"), png, "per profile")

        XCTAssertEqual(try cache.removeIcons(keepingHosts: [], profileID: "p-0000none"), 0, "no folder is fine")
        XCTAssertEqual(try cache.removeIcons(keepingHosts: [], profileID: "../escape"), 0)
    }

    func testHostOfAURL() {
        XCTAssertEqual(FaviconCache.host(of: "https://Example.COM:8080/a?b"), "example.com")
        XCTAssertNil(FaviconCache.host(of: "file:///etc/hosts"))
    }

    func testNonHTTPURLsAreIgnored() throws {
        let (cache, root) = try makeCache()
        for url in ["file:///etc/hosts", "about:blank", "data:image/png;base64,AAAA", "chrome://settings", "", "not a url",
                    "https:///no-host"] {
            XCTAssertFalse(try cache.store(png, forURL: url, profileID: "personal"), url)
            XCTAssertNil(cache.pngData(forURL: url, profileID: "personal"), url)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path), "nothing was written")
    }

    func testAnInvalidProfileIDIsIgnored() throws {
        let (cache, _) = try makeCache()
        XCTAssertFalse(try cache.store(png, forURL: "https://example.com/", profileID: "../x"))
        XCTAssertNil(cache.pngData(forURL: "https://example.com/", profileID: "../x"))
    }

    func testTheCacheLivesInTheDataRoot() {
        let paths = AppPaths(root: URL(fileURLWithPath: "/r", isDirectory: true))
        XCTAssertEqual(paths.favicons.path, "/r/Favicons")
    }
}
