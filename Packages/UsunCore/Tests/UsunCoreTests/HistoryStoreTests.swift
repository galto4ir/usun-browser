import XCTest
@testable import UsunCore

final class HistoryStoreTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func makeStore() throws -> BrowserStore {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        _ = try store.profilesCreatingDefault()
        try store.insertProfile(ProfileRecord(id: "p-0000work", name: "Work", icon: "💼", color: "#6366ff", position: 1))
        return store
    }

    /// FTS5's own check that the index matches the history table.
    private func assertIndexIsConsistent(_ store: BrowserStore, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNoThrow(try store.database.execute("INSERT INTO history_fts(history_fts) VALUES('integrity-check')"),
                         file: file, line: line)
    }

    func testCredentialsAreNeverStored() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "personal", url: "https://user:pass@usun.dev/", title: "", at: t0)
        try store.history.updateTitle(profileID: "personal", url: "https://user:pass@usun.dev/", title: "Usun")
        let entry = try XCTUnwrap(try store.history.entry(profileID: "personal", url: "https://usun.dev/"))
        XCTAssertEqual(entry.title, "Usun")
        XCTAssertTrue(try store.history.search(profileID: "personal", query: "pass", limit: 5).isEmpty)
    }

    func testAVisitIsAddedThenCounted() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "personal", url: "https://usun.dev/", title: "", at: t0)
        try store.history.updateTitle(profileID: "personal", url: "https://usun.dev/", title: "Usun")
        try store.history.recordVisit(profileID: "personal", url: "https://usun.dev/", title: "", at: t0 + 60)

        let entry = try XCTUnwrap(try store.history.entry(profileID: "personal", url: "https://usun.dev/"))
        XCTAssertEqual(entry.visitCount, 2)
        XCTAssertEqual(entry.title, "Usun", "an empty title never replaces a known one")
        XCTAssertEqual(entry.lastVisit, t0 + 60)

        try store.history.recordVisit(profileID: "personal", url: "https://usun.dev/", title: "Usun Home", at: t0 + 120)
        XCTAssertEqual(try store.history.entry(profileID: "personal", url: "https://usun.dev/")?.title, "Usun Home")
        assertIndexIsConsistent(store)
    }

    func testOnlyWebAndFilePagesAreRecorded() throws {
        let store = try makeStore()
        for url in ["about:blank", "data:text/html,hi", "view-source:https://a.com/", "chrome://version", ""] {
            try store.history.recordVisit(profileID: "personal", url: url, title: "X", at: t0)
            XCTAssertNil(try store.history.entry(profileID: "personal", url: url), url)
        }
        try store.history.recordVisit(profileID: "personal", url: "file:///tmp/a.html", title: "A", at: t0)
        XCTAssertNotNil(try store.history.entry(profileID: "personal", url: "file:///tmp/a.html"))
    }

    func testSearchMatchesEveryWordInTitleOrURLAnyCase() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "personal", url: "https://github.com/usun/browser", title: "Usun Browser", at: t0)
        try store.history.recordVisit(profileID: "personal", url: "https://swift.org/", title: "Swift", at: t0 + 1)
        try store.history.recordVisit(profileID: "personal", url: "https://example.com/", title: "Browser news", at: t0 + 2)

        XCTAssertEqual(try store.history.search(profileID: "personal", query: "BROWSER", limit: 10).map(\.url),
                       ["https://example.com/", "https://github.com/usun/browser"], "newest first")
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "browser github", limit: 10).map(\.url),
                       ["https://github.com/usun/browser"])
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "wift", limit: 10).map(\.url),
                       ["https://swift.org/"], "substrings match (trigram index)")
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "nothing-like-this", limit: 10), [])
    }

    func testShortWordsAreMatchedToo() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "personal", url: "https://go.dev/", title: "The Go Programming Language", at: t0)
        try store.history.recordVisit(profileID: "personal", url: "https://swift.org/", title: "Swift", at: t0)
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "go", limit: 10).map(\.url), ["https://go.dev/"])
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "go language", limit: 10).map(\.url),
                       ["https://go.dev/"])
    }

    func testSearchIsPerProfileAndLimited() throws {
        let store = try makeStore()
        for i in 0..<5 {
            try store.history.recordVisit(profileID: "personal", url: "https://a.com/\(i)", title: "Page \(i)", at: t0 + Double(i))
        }
        try store.history.recordVisit(profileID: "p-0000work", url: "https://work.com/", title: "Page work", at: t0)
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "page", limit: 3).map(\.url),
                       ["https://a.com/4", "https://a.com/3", "https://a.com/2"])
        XCTAssertEqual(try store.history.search(profileID: "p-0000work", query: "page", limit: 10).map(\.url),
                       ["https://work.com/"])
    }

    func testSearchFindsTheNewTitleNotTheOld() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "personal", url: "https://a.com/", title: "Loading", at: t0)
        try store.history.updateTitle(profileID: "personal", url: "https://a.com/", title: "Quarterly report")
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "quarterly", limit: 10).count, 1)
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "loading", limit: 10).count, 0)
        assertIndexIsConsistent(store)
    }

    func testQueriesWithQuotesAndWildcardsAreLiteral() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "personal", url: "https://a.com/", title: "He said \"hi\" 100%", at: t0)
        try store.history.recordVisit(profileID: "personal", url: "https://b.com/", title: "Other", at: t0)
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "\"hi\"", limit: 10).map(\.url), ["https://a.com/"])
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "0%", limit: 10).map(\.url), ["https://a.com/"])
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "_", limit: 10), [])
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "AND OR NOT", limit: 10), [])
    }

    func testDeletingAProfileDeletesItsHistory() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "p-0000work", url: "https://work.com/", title: "Work page", at: t0)
        try store.history.recordVisit(profileID: "personal", url: "https://home.com/", title: "Home page", at: t0)
        try store.deleteProfile(id: "p-0000work")
        XCTAssertEqual(try store.history.search(profileID: "p-0000work", query: "page", limit: 10), [])
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "page", limit: 10).count, 1)
        assertIndexIsConsistent(store)
    }

    func testClearAndPrune() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "personal", url: "https://old.com/", title: "Old", at: t0)
        try store.history.recordVisit(profileID: "personal", url: "https://new.com/", title: "New", at: t0 + 1000)
        try store.history.recordVisit(profileID: "p-0000work", url: "https://work.com/", title: "Work", at: t0)

        try store.history.prune(before: t0 + 500)
        XCTAssertNil(try store.history.entry(profileID: "personal", url: "https://old.com/"))
        XCTAssertNil(try store.history.entry(profileID: "p-0000work", url: "https://work.com/"))
        XCTAssertNotNil(try store.history.entry(profileID: "personal", url: "https://new.com/"))

        try store.history.recordVisit(profileID: "p-0000work", url: "https://work.com/", title: "Work", at: t0 + 1000)
        try store.history.clear(profileID: "personal")
        XCTAssertNil(try store.history.entry(profileID: "personal", url: "https://new.com/"))
        XCTAssertNotNil(try store.history.entry(profileID: "p-0000work", url: "https://work.com/"), "other profiles keep theirs")
        assertIndexIsConsistent(store)
        XCTAssertEqual(HistoryStore.retention, 365 * 24 * 3600)
    }
}
