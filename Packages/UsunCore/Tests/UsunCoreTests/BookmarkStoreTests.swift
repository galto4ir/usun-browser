import XCTest
@testable import UsunCore

final class BookmarkStoreTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func makeStore() throws -> BrowserStore {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        _ = try store.profilesCreatingDefault()
        try store.insertProfile(ProfileRecord(id: "p-0000work", name: "Work", icon: "💼", color: "#6366ff", position: 1))
        return store
    }

    private func bookmark(_ url: String, _ title: String, profile: String = "personal", at offset: TimeInterval = 0) -> BookmarkRecord {
        BookmarkRecord(profileID: profile, url: url, title: title, created: t0 + offset)
    }

    func testAddFindAndRemove() throws {
        let store = try makeStore()
        try store.bookmarks.add(bookmark("https://usun.dev/", "Usun"))
        XCTAssertTrue(try store.bookmarks.isBookmarked(profileID: "personal", url: "https://usun.dev/"))
        XCTAssertFalse(try store.bookmarks.isBookmarked(profileID: "p-0000work", url: "https://usun.dev/"))

        try store.bookmarks.remove(profileID: "personal", url: "https://usun.dev/")
        XCTAssertFalse(try store.bookmarks.isBookmarked(profileID: "personal", url: "https://usun.dev/"))
    }

    func testCredentialsAreNeverStored() throws {
        let store = try makeStore()
        try store.bookmarks.add(bookmark("https://user:pass@usun.dev/", "Usun"))
        XCTAssertEqual(try store.bookmarks.all(profileID: "personal").map(\.url), ["https://usun.dev/"])
        XCTAssertTrue(try store.bookmarks.isBookmarked(profileID: "personal", url: "https://user:pass@usun.dev/"))
        try store.bookmarks.remove(profileID: "personal", url: "https://user:pass@usun.dev/")
        XCTAssertTrue(try store.bookmarks.all(profileID: "personal").isEmpty)
    }

    func testAddingTheSameURLAgainKeepsOneWithTheNewTitle() throws {
        let store = try makeStore()
        try store.bookmarks.add(bookmark("https://usun.dev/", "Old"))
        try store.bookmarks.add(bookmark("https://usun.dev/", "New", at: 10))
        let all = try store.bookmarks.all(profileID: "personal")
        XCTAssertEqual(all.map(\.title), ["New"])
        XCTAssertEqual(all.first?.created, t0, "it keeps its place (created date)")
    }

    func testAllIsNewestFirstAndPerProfile() throws {
        let store = try makeStore()
        try store.bookmarks.add(bookmark("https://a.com/", "A", at: 1))
        try store.bookmarks.add(bookmark("https://b.com/", "B", at: 2))
        try store.bookmarks.add(bookmark("https://w.com/", "W", profile: "p-0000work"))
        XCTAssertEqual(try store.bookmarks.all(profileID: "personal").map(\.title), ["B", "A"])
        XCTAssertEqual(try store.bookmarks.all(profileID: "p-0000work").map(\.title), ["W"])
    }

    func testSearchNeedsEveryWordAndEscapesWildcards() throws {
        let store = try makeStore()
        try store.bookmarks.add(bookmark("https://github.com/usun", "Usun on GitHub", at: 1))
        try store.bookmarks.add(bookmark("https://news.com/", "100% news_today", at: 2))
        XCTAssertEqual(try store.bookmarks.search(profileID: "personal", query: "usun github", limit: 10).map(\.title),
                       ["Usun on GitHub"])
        XCTAssertEqual(try store.bookmarks.search(profileID: "personal", query: "%", limit: 10).map(\.title),
                       ["100% news_today"])
        XCTAssertEqual(try store.bookmarks.search(profileID: "personal", query: "us_n", limit: 10), [], "_ is a literal underscore, not any character")
        XCTAssertEqual(try store.bookmarks.search(profileID: "personal", query: "COM", limit: 1).map(\.title),
                       ["100% news_today"], "newest first, limited")
    }

    func testDeletingAProfileDeletesItsBookmarks() throws {
        let store = try makeStore()
        try store.bookmarks.add(bookmark("https://w.com/", "W", profile: "p-0000work"))
        try store.deleteProfile(id: "p-0000work")
        XCTAssertEqual(try store.bookmarks.all(profileID: "p-0000work"), [])
    }
}
