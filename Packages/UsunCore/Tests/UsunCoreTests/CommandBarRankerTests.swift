import XCTest
@testable import UsunCore

final class CommandBarRankerTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let ranker = CommandBarRanker(resolver: AddressResolver(searchEngine: .google))

    private func tab(_ id: String, _ title: String, _ url: String, profile: String = "personal",
                     section: TabSection = .today, age: TimeInterval = 0) -> TabRecord {
        TabRecord(id: id, profileID: profile, section: section, url: url, title: title,
                  lastActive: now - age, created: now - age)
    }

    private func visit(_ id: Int64, _ title: String, _ url: String, count: Int = 1, age: TimeInterval = 0) -> HistoryEntry {
        HistoryEntry(id: id, profileID: "personal", url: url, title: title, visitCount: count, lastVisit: now - age)
    }

    private func ids(_ items: [CommandBarItem]) -> [String] { items.map(\.id) }

    func testEmptyQueryShowsThisProfilesTabsMostRecentFirst() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("a", "A", "https://a.com/", age: 50), tab("b", "B", "https://b.com/", age: 10),
                                      tab("c", "C", "https://c.com/", age: 20)]
        sources.excludedTabIDs = ["c"]
        sources.history = [visit(1, "A", "https://a.com/")]
        XCTAssertEqual(ids(ranker.results(for: "  ", in: sources, now: now)), ["tab:b", "tab:a"])
    }

    func testGroupsComeInSpecOrderWithSearchLast() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("t", "Swift tab", "https://t.com/")]
        sources.otherProfileTabs = [tab("o", "Swift other", "https://o.com/", profile: "p-0000work")]
        sources.archivedTabs = [tab("r", "Swift archived", "https://r.com/", section: .archived)]
        sources.bookmarks = [BookmarkRecord(id: "k", profileID: "personal", url: "https://k.com/", title: "Swift mark", created: now)]
        sources.history = [visit(7, "Swift history", "https://h.com/")]
        let items = ranker.results(for: "swift", in: sources, now: now)
        XCTAssertEqual(ids(items).dropLast(), ["tab:t", "tab:o", "archived:r", "bookmark:k", "history:7"])
        guard case .search(let query, let url)? = items.last else { return XCTFail("no search row: \(items)") }
        XCTAssertEqual(query, "swift")
        XCTAssertEqual(url.host, "www.google.com")
    }

    func testAnAddressGoesFirstAndHasNoSearchRow() {
        var sources = CommandBarSources()
        sources.history = [visit(1, "GitHub repo", "https://github.com/usun/browser")]
        let items = ranker.results(for: "github.com", in: sources, now: now)
        XCTAssertEqual(ids(items), ["go:https://github.com", "history:1"])
    }

    func testAURLShownAsATabIsNotRepeatedLower() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("t", "Usun", "https://www.usun.dev/")]
        sources.bookmarks = [BookmarkRecord(id: "k", profileID: "personal", url: "http://usun.dev", title: "Usun", created: now)]
        sources.history = [visit(1, "Usun", "https://usun.dev/"), visit(2, "Usun docs", "https://usun.dev/docs")]
        XCTAssertEqual(ids(ranker.results(for: "usun", in: sources, now: now)).dropLast(), ["tab:t", "history:2"])
    }

    func testEveryWordMustMatchInAnyOrder() {
        var sources = CommandBarSources()
        sources.history = [visit(1, "Swift Forums", "https://forums.swift.org/"), visit(2, "Swift", "https://swift.org/")]
        XCTAssertEqual(ids(ranker.results(for: "forums swift", in: sources, now: now)).dropLast(), ["history:1"])
        XCTAssertEqual(ids(ranker.results(for: "swift nothing", in: sources, now: now)).count, 1, "only the search row")
    }

    func testBetterMatchesComeFirstWithinAGroup() {
        var sources = CommandBarSources()
        sources.history = [
            visit(1, "Learn about Taylorswift", "https://music.com/x"),   // inside a title word
            visit(2, "Programming in Swift", "https://books.com/y"),        // a title word starts with it
            visit(3, "Swift.org", "https://swift.org/"),                    // the title starts with it
        ]
        XCTAssertEqual(ids(ranker.results(for: "swi", in: sources, now: now)).dropLast(),
                       ["history:3", "history:2", "history:1"])
    }

    func testMoreVisitsAndRecentVisitsRankHigher() {
        var sources = CommandBarSources()
        sources.history = [
            visit(1, "Docs old", "https://a.com/docs", count: 1, age: 60 * 86_400),
            visit(2, "Docs often", "https://b.com/docs", count: 15, age: 60 * 86_400),
            visit(3, "Docs today", "https://c.com/docs", count: 1, age: 60),
        ]
        XCTAssertEqual(ids(ranker.results(for: "docs", in: sources, now: now)).dropLast(),
                       ["history:3", "history:2", "history:1"])
    }

    func testEachGroupIsLimited() {
        var sources = CommandBarSources()
        sources.history = (1...10).map { visit(Int64($0), "Page \($0)", "https://a.com/\($0)") }
        let history = ranker.results(for: "page", in: sources, now: now).filter { if case .history = $0 { true } else { false } }
        XCTAssertEqual(history.count, ranker.limits.history)
    }

    func testDiacriticsAndCaseAreIgnored() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("m", "München Wetter", "https://wetter.de/")]
        XCTAssertEqual(ids(ranker.results(for: "MUNCHEN", in: sources, now: now)).first, "tab:m")
    }

    func testTheEditedTabIsNotOffered() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("e", "Swift", "https://swift.org/"), tab("f", "Swift Forums", "https://forums.swift.org/")]
        sources.excludedTabIDs = ["e"]
        XCTAssertEqual(ids(ranker.results(for: "swift", in: sources, now: now)).dropLast(), ["tab:f"])
    }

    func testEveryExcludedTabIsLeftOut() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("a", "Swift A", "https://a.swift.org/"), tab("b", "Swift B", "https://b.swift.org/"),
                                      tab("c", "Swift C", "https://c.swift.org/")]
        sources.excludedTabIDs = ["a", "b"]
        XCTAssertEqual(ids(ranker.results(for: "swift", in: sources, now: now)).filter { $0.hasPrefix("tab:") }, ["tab:c"])
        XCTAssertEqual(ids(ranker.results(for: "", in: sources, now: now)), ["tab:c"])
    }

    func testCommandsMatchWordStartsAndKeywords() {
        var sources = CommandBarSources()
        sources.commands = [
            CommandBarCommand(id: "new-profile", title: "New Profile", keywords: ["create", "add"], shortcut: "⇧⌘N"),
            CommandBarCommand(id: "toggle-sidebar", title: "Hide Sidebar", keywords: ["sidebar"], shortcut: "⌘S"),
        ]
        XCTAssertEqual(ids(ranker.results(for: "new pro", in: sources, now: now)).first, "command:new-profile")
        XCTAssertEqual(ids(ranker.results(for: "create", in: sources, now: now)).first, "command:new-profile")
        XCTAssertEqual(ids(ranker.results(for: "side", in: sources, now: now)).first, "command:toggle-sidebar")
        XCTAssertEqual(ids(ranker.results(for: "ofile", in: sources, now: now)), ["search:https://www.google.com/search?q=ofile"],
                       "the middle of a word doesn't find a command")
        XCTAssertEqual(ids(ranker.results(for: "crea", in: sources, now: now)), ["search:https://www.google.com/search?q=crea"],
                       "a keyword only matches whole")
        XCTAssertEqual(ids(ranker.results(for: "n", in: sources, now: now)), ["search:https://www.google.com/search?q=n"],
                       "one character never shows commands")
        XCTAssertEqual(ids(ranker.results(for: "ne", in: sources, now: now)).first, "command:new-profile")
    }

    func testCommandsComeAfterThisProfilesTabsAndBeforeOtherProfiles() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("t", "Close encounters", "https://film.example/")]
        sources.otherProfileTabs = [tab("o", "Close shave", "https://shave.example/", profile: "p-0000work")]
        sources.commands = [CommandBarCommand(id: "archive-tab", title: "Archive Tab", keywords: ["close"])]
        XCTAssertEqual(ids(ranker.results(for: "close", in: sources, now: now)).dropLast(),
                       ["tab:t", "command:archive-tab", "tab:o"])
    }

    func testAFullURLInTheQueryMatches() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("g", "Repo", "https://github.com/x")]
        sources.history = [visit(3, "Docs", "http://www.example.com/docs")]
        XCTAssertEqual(ids(ranker.results(for: "https://github.com/x", in: sources, now: now)),
                       ["go:https://github.com/x", "tab:g"])
        XCTAssertEqual(ids(ranker.results(for: "https://www.example.com/docs", in: sources, now: now)),
                       ["go:https://www.example.com/docs", "history:3"])
    }

    func testDisplayURL() {
        XCTAssertEqual(CommandBarRanker.displayURL("https://www.usun.dev/"), "usun.dev")
        XCTAssertEqual(CommandBarRanker.displayURL("http://localhost:3000/a"), "localhost:3000/a")
        XCTAssertEqual(CommandBarRanker.displayURL("file:///tmp/a.html"), "file:///tmp/a.html")
    }
}
