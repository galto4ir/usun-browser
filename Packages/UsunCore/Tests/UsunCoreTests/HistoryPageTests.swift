import XCTest
@testable import UsunCore

/// The History page: its address, the address bar, paging and deleting, days.
final class HistoryPageTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func makeStore() throws -> BrowserStore {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        _ = try store.profilesCreatingDefault()
        try store.insertProfile(ProfileRecord(id: "p-0000work", name: "Work", icon: "💼", color: "#6366ff", position: 1))
        return store
    }

    // MARK: The page's address

    func testInternalPages() {
        XCTAssertEqual(InternalPage(url: "chrome://history"), .history)
        XCTAssertEqual(InternalPage(url: "chrome://history/"), .history)
        XCTAssertEqual(InternalPage(url: "CHROME://History/"), .history)
        XCTAssertNil(InternalPage(url: "chrome://version/"))
        XCTAssertNil(InternalPage(url: "https://history.com/"))
        XCTAssertEqual(InternalPage(url: "about:blank#history"), .history)
        XCTAssertNil(InternalPage(url: "about:blank"))
        XCTAssertNil(InternalPage(url: "about:blank#nothing"))
        XCTAssertEqual(InternalPage.history.url, "chrome://history")
        XCTAssertEqual(InternalPage.history.engineURL, "about:blank#history")
        XCTAssertEqual(CommandBarRanker.displayURL("about:blank#history"), "chrome://history")
        XCTAssertEqual(InternalPage.history.title, "History")
    }

    func testOnlyWebAndFilePagesGoInTheHistory() {
        XCTAssertTrue(HistoryStore.isRecorded("https://usun.dev/"))
        XCTAssertTrue(HistoryStore.isRecorded("http://localhost:3000/"))
        XCTAssertTrue(HistoryStore.isRecorded("file:///tmp/a.html"))
        XCTAssertFalse(HistoryStore.isRecorded("chrome://history"))
        XCTAssertFalse(HistoryStore.isRecorded("chrome://version/"))
        XCTAssertFalse(HistoryStore.isRecorded("about:blank"))
        XCTAssertFalse(HistoryStore.isRecorded("data:text/html,hi"))
    }

    func testTheHistoryTabIsTitledHistory() {
        let record = TabRecord(id: "t", profileID: "personal", url: "chrome://history", lastActive: t0, created: t0)
        XCTAssertEqual(record.displayTitle, "History")
    }

    func testTheAddressBarOpensChromePages() {
        let resolver = AddressResolver()
        XCTAssertEqual(resolver.resolve("chrome://history")?.absoluteString, "chrome://history")
        XCTAssertEqual(resolver.resolve("chrome://version")?.absoluteString, "chrome://version")
        XCTAssertEqual(resolver.resolve("chrome://crash")?.absoluteString, "chrome://crash")
        XCTAssertTrue(resolver.isAddress("chrome://gpu"))
        // No page name: a search.
        XCTAssertFalse(resolver.isAddress("chrome://"))
        XCTAssertFalse(resolver.isAddress("chrome: the browser"))
    }

    // MARK: Paging and deleting

    func testEntriesPageNewestFirst() throws {
        let store = try makeStore()
        for i in 0..<5 {
            try store.history.recordVisit(profileID: "personal", url: "https://s\(i).com/", title: "S\(i)",
                                          at: t0.addingTimeInterval(Double(i) * 60))
        }
        try store.history.recordVisit(profileID: "p-0000work", url: "https://work.com/", title: "", at: t0)

        let first = try store.history.entries(profileID: "personal", before: nil, limit: 2)
        XCTAssertEqual(first.map(\.url), ["https://s4.com/", "https://s3.com/"])
        let next = try store.history.entries(profileID: "personal", before: first.last, limit: 10)
        XCTAssertEqual(next.map(\.url), ["https://s2.com/", "https://s1.com/", "https://s0.com/"])
    }

    func testEntriesWithTheSameTimeAreNotSkippedBetweenPages() throws {
        let store = try makeStore()
        for i in 0..<4 {
            try store.history.recordVisit(profileID: "personal", url: "https://s\(i).com/", title: "", at: t0)
        }
        let first = try store.history.entries(profileID: "personal", before: nil, limit: 2)
        let next = try store.history.entries(profileID: "personal", before: first.last, limit: 10)
        XCTAssertEqual(Set((first + next).map(\.url)).count, 4)
    }

    func testDeleteEntries() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "personal", url: "https://a.com/", title: "A", at: t0)
        try store.history.recordVisit(profileID: "personal", url: "https://b.com/", title: "B", at: t0)
        let a = try XCTUnwrap(try store.history.entry(profileID: "personal", url: "https://a.com/"))
        try store.history.delete(profileID: "personal", ids: [a.id])
        XCTAssertEqual(try store.history.entries(profileID: "personal", before: nil, limit: 10).map(\.url), ["https://b.com/"])
        XCTAssertTrue(try store.history.search(profileID: "personal", query: "a.com", limit: 5).isEmpty)
        // Another profile's ids are left alone.
        let b = try XCTUnwrap(try store.history.entry(profileID: "personal", url: "https://b.com/"))
        try store.history.delete(profileID: "p-0000work", ids: [b.id])
        XCTAssertNotNil(try store.history.entry(profileID: "personal", url: "https://b.com/"))
    }

    func testDeleteSince() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "personal", url: "https://old.com/", title: "", at: t0)
        try store.history.recordVisit(profileID: "personal", url: "https://new.com/", title: "", at: t0.addingTimeInterval(7200))
        try store.history.recordVisit(profileID: "p-0000work", url: "https://work.com/", title: "", at: t0.addingTimeInterval(7200))
        try store.history.delete(profileID: "personal", since: t0.addingTimeInterval(3600))
        XCTAssertEqual(try store.history.entries(profileID: "personal", before: nil, limit: 10).map(\.url), ["https://old.com/"])
        XCTAssertEqual(try store.history.entries(profileID: "p-0000work", before: nil, limit: 10).count, 1)
    }

    // MARK: Days

    func testDaysGroupNewestFirstWithFriendlyTitles() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let locale = Locale(identifier: "en_GB")
        // Monday 21 December 2026, 15:00 UTC.
        let now = DateComponents(calendar: calendar, year: 2026, month: 12, day: 21, hour: 15).date!
        func entry(_ id: Int64, hoursAgo: Double) -> HistoryEntry {
            HistoryEntry(id: id, profileID: "p", url: "https://\(id).com/", title: "", visitCount: 1,
                         lastVisit: now.addingTimeInterval(-hoursAgo * 3600))
        }
        let entries = [entry(1, hoursAgo: 1), entry(2, hoursAgo: 14), entry(3, hoursAgo: 20),
                       entry(4, hoursAgo: 60), entry(5, hoursAgo: 24 * 400)]
        let days = HistoryDay.group(entries, now: now, calendar: calendar, locale: locale)
        XCTAssertEqual(days.map(\.title), ["Today", "Yesterday", "Saturday 19 December", "Sunday, 16 November 2025"])
        XCTAssertEqual(days.map { $0.entries.map(\.id) }, [[1, 2], [3], [4], [5]])
    }
}
