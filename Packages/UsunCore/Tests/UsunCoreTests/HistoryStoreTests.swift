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

    func testSiteIconHostsAreTheHistorysAndTheOpenTabsHosts() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "personal", url: "https://Visited.example/a", title: "", at: t0)
        try store.history.recordVisit(profileID: "personal", url: "file:///tmp/x.html", title: "", at: t0)
        try store.history.recordVisit(profileID: "p-0000work", url: "https://work.example/", title: "", at: t0)
        let tab = { (id: String, section: TabSection, url: String) in
            TabRecord(id: id, profileID: "personal", section: section, position: 0, url: url, title: "",
                      lastActive: self.t0, created: self.t0)
        }
        try store.replaceOpenTabs(profileID: "personal", with: [
            tab("f", .favorite, "https://favorite.example/"), tab("p", .pinned, "https://pinned.example/"),
            tab("t", .today, "https://today.example/"),
        ])
        try store.archive([tab("a", .today, "https://archived.example/")],
                          keepingOpen: try store.openTabs(profileID: "personal"), profileID: "personal")

        XCTAssertEqual(try store.siteIconHosts(profileID: "personal"),
                       ["visited.example", "favorite.example", "pinned.example", "today.example"])
        XCTAssertEqual(try store.siteIconHosts(profileID: "p-0000work"), ["work.example"])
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

    func testImportAddsNewRows() throws {
        let store = try makeStore()
        let written = try store.history.importEntries([
            ImportedVisit(url: "https://usun.dev/", title: "Usun Imported", visitCount: 7, lastVisit: t0),
            ImportedVisit(url: "file:///tmp/a.html", title: "", visitCount: 0, lastVisit: t0 + 1),
        ], profileID: "p-0000work")
        XCTAssertEqual(written, 2)

        let entry = try XCTUnwrap(try store.history.entry(profileID: "p-0000work", url: "https://usun.dev/"))
        XCTAssertEqual(entry.title, "Usun Imported")
        XCTAssertEqual(entry.visitCount, 7)
        XCTAssertEqual(entry.lastVisit, t0)
        XCTAssertEqual(try store.history.entry(profileID: "p-0000work", url: "file:///tmp/a.html")?.visitCount, 1,
                       "a page in the history was visited at least once")
        XCTAssertNil(try store.history.entry(profileID: "personal", url: "https://usun.dev/"), "only that profile")
        XCTAssertEqual(try store.history.search(profileID: "p-0000work", query: "imported", limit: 5).map(\.url),
                       ["https://usun.dev/"])
        assertIndexIsConsistent(store)
        XCTAssertEqual(try store.history.importEntries([], profileID: "personal"), 0)
    }

    func testImportMergesWithExistingRows() throws {
        let store = try makeStore()
        for offset in [0.0, 60, 120] {
            try store.history.recordVisit(profileID: "personal", url: "https://a.com/", title: "A", at: t0 + offset)
        }
        try store.history.recordVisit(profileID: "personal", url: "https://b.com/", title: "B", at: t0)

        try store.history.importEntries([
            // Fewer visits, earlier, no title: nothing changes.
            ImportedVisit(url: "https://a.com/", title: "", visitCount: 2, lastVisit: t0 - 500),
            // More visits, later, a title: all three are taken.
            ImportedVisit(url: "https://b.com/", title: "B imported", visitCount: 9, lastVisit: t0 + 900),
        ], profileID: "personal")

        let a = try XCTUnwrap(try store.history.entry(profileID: "personal", url: "https://a.com/"))
        XCTAssertEqual(a.title, "A", "an empty title never replaces a title")
        XCTAssertEqual(a.visitCount, 3)
        XCTAssertEqual(a.lastVisit, t0 + 120)
        let b = try XCTUnwrap(try store.history.entry(profileID: "personal", url: "https://b.com/"))
        XCTAssertEqual(b.title, "B imported")
        XCTAssertEqual(b.visitCount, 9)
        XCTAssertEqual(b.lastVisit, t0 + 900)
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "imported", limit: 5).map(\.url), ["https://b.com/"])
        assertIndexIsConsistent(store)
    }

    func testAnImportedTitleReplacesTheStoredOneOnlyIfItIsNewer() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "personal", url: "https://old.com/", title: "Stored", at: t0)
        try store.history.recordVisit(profileID: "personal", url: "https://new.com/", title: "Stored", at: t0)
        try store.history.recordVisit(profileID: "personal", url: "https://untitled.com/", title: "", at: t0)
        try store.history.importEntries([
            // An earlier visit: the stored title stays.
            ImportedVisit(url: "https://old.com/", title: "Imported", lastVisit: t0 - 60),
            // A later visit: its title is the newer one.
            ImportedVisit(url: "https://new.com/", title: "Imported", lastVisit: t0 + 60),
            // No stored title: any title is better.
            ImportedVisit(url: "https://untitled.com/", title: "Imported", lastVisit: t0 - 60),
        ], profileID: "personal")
        XCTAssertEqual(try store.history.entry(profileID: "personal", url: "https://old.com/")?.title, "Stored")
        XCTAssertEqual(try store.history.entry(profileID: "personal", url: "https://new.com/")?.title, "Imported")
        XCTAssertEqual(try store.history.entry(profileID: "personal", url: "https://untitled.com/")?.title, "Imported")
        assertIndexIsConsistent(store)
    }

    func testTheImportCountIsOfDistinctRows() throws {
        let store = try makeStore()
        let written = try store.history.importEntries([
            ImportedVisit(url: "https://usun.dev/", title: "A", lastVisit: t0),
            ImportedVisit(url: "https://user:pass@usun.dev/", title: "B", lastVisit: t0 + 1),
            ImportedVisit(url: "https://usun.dev/", title: "", lastVisit: t0 - 1),
            ImportedVisit(url: "https://other.dev/", title: "C", lastVisit: t0),
        ], profileID: "personal")
        XCTAssertEqual(written, 2)
        XCTAssertEqual(try store.history.entry(profileID: "personal", url: "https://usun.dev/")?.title, "B",
                       "the latest visit's title")
    }

    func testImportSkipsNonWebPagesAndStripsCredentials() throws {
        let store = try makeStore()
        let written = try store.history.importEntries([
            ImportedVisit(url: "chrome://settings/", title: "Settings", lastVisit: t0),
            ImportedVisit(url: "javascript:alert(1)", title: "JS", lastVisit: t0),
            ImportedVisit(url: "", title: "Nothing", lastVisit: t0),
            ImportedVisit(url: "https://user:pass@usun.dev/", title: "Usun", visitCount: 2, lastVisit: t0),
        ], profileID: "personal")
        XCTAssertEqual(written, 1)
        XCTAssertEqual(try store.history.entry(profileID: "personal", url: "https://usun.dev/")?.visitCount, 2)
        XCTAssertTrue(try store.history.search(profileID: "personal", query: "pass", limit: 5).isEmpty)
        XCTAssertEqual(try store.database.query("SELECT count(*) AS n FROM history").first?.integer("n"), 1)
        assertIndexIsConsistent(store)
    }

    func testALargeImportIsWrittenAcrossSeveralTransactions() throws {
        let store = try makeStore()
        let visits = (0..<12_000).map { index in
            ImportedVisit(url: "https://usun.dev/\(index)", title: "Page \(index)", visitCount: index % 7 + 1,
                          lastVisit: t0 + Double(index))
        }
        XCTAssertGreaterThan(visits.count, 2 * HistoryStore.importChunkSize, "spans three transactions")
        XCTAssertEqual(try store.history.importEntries(visits, profileID: "p-0000work"), 12_000)
        XCTAssertEqual(try store.database.query("SELECT count(*) AS n FROM history").first?.integer("n"), 12_000)
        for index in [0, 4_999, 5_000, 9_999, 10_000, 11_999] {
            let entry = try XCTUnwrap(try store.history.entry(profileID: "p-0000work", url: "https://usun.dev/\(index)"))
            XCTAssertEqual(entry.title, "Page \(index)")
            XCTAssertEqual(entry.visitCount, index % 7 + 1)
            XCTAssertEqual(entry.lastVisit, t0 + Double(index))
        }
        XCTAssertEqual(try store.history.search(profileID: "p-0000work", query: "Page 11999", limit: 5).map(\.url),
                       ["https://usun.dev/11999"])
        assertIndexIsConsistent(store)
    }

    func testAFailedImportWritesNothing() throws {
        let store = try makeStore()
        XCTAssertThrowsError(try store.history.importEntries([
            ImportedVisit(url: "https://usun.dev/", title: "Usun", lastVisit: t0),
        ], profileID: "p-nosuchprofile"))
        XCTAssertEqual(try store.database.query("SELECT count(*) AS n FROM history").first?.integer("n"), 0)
    }
}
