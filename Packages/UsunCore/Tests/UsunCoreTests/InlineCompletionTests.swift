import XCTest
@testable import UsunCore

/// The search field fills in the best match as you type, as Spotlight does.
final class InlineCompletionTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let ranker = CommandBarRanker(resolver: AddressResolver(searchEngine: .google))

    private func tab(_ id: String, _ title: String, _ url: String) -> TabRecord {
        TabRecord(id: id, profileID: "personal", url: url, title: title, lastActive: now, created: now)
    }

    private func visit(_ id: Int64, _ title: String, _ url: String, count: Int = 1) -> HistoryEntry {
        HistoryEntry(id: id, profileID: "personal", url: url, title: title, visitCount: count, lastVisit: now)
    }

    /// The first result, and what it adds to the text.
    private func top(_ query: String, _ sources: CommandBarSources, completes: Bool = true,
                     searchFirst: Bool = false) -> (id: String?, suffix: String?) {
        let items = ranker.results(for: query, in: sources, now: now, completes: completes, searchFirst: searchFirst)
        XCTAssertEqual(Set(items.map(\.id)).count, items.count, "no row twice")
        return (items.first?.id, items.first.flatMap { $0.completion(of: query) })
    }

    func testATitleIsFilledInKeepingWhatWasTyped() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("a", "New instruments", "https://a.com/"), tab("b", "Instruments", "https://b.com/")]
        let result = top("ins", sources)
        XCTAssertEqual(result.id, "tab:b")
        XCTAssertEqual(result.suffix, "truments")
        XCTAssertEqual(top("INS", sources).suffix, "truments")
        XCTAssertEqual(top("instruments", sources).suffix, "")
    }

    func testAnAddressIsFilledInWithoutItsScheme() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("a", "Inbox", "https://www.github.com/inbox")]
        XCTAssertEqual(top("git", sources).suffix, "hub.com/inbox")
        XCTAssertNil(top("box", sources).suffix, "only from the start")
    }

    func testHistoryCompletesToTheSiteVisitedMost() {
        var sources = CommandBarSources()
        sources.history = [visit(1, "A gist", "https://gitlab.com/a", count: 2),
                           visit(2, "Repo", "https://github.com/usun/browser", count: 3),
                           visit(3, "Issue", "https://github.com/usun/browser/issues/1", count: 1)]
        XCTAssertEqual(top("git", sources).id, "go:https://github.com")
        XCTAssertEqual(top("git", sources).suffix, "hub.com")
        sources.history.append(visit(4, "GitHub", "https://github.com/"))
        XCTAssertEqual(top("git", sources).id, "history:4", "the site's own entry when there is one")
        XCTAssertEqual(top("github.com/usun/browser/i", sources).suffix, "ssues/1")
        sources.history = [visit(5, "App", "http://localhost:3000/app")]
        XCTAssertEqual(top("local", sources).id, "go:http://localhost:3000")
    }

    func testAnOpenTabComesBeforeHistory() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("a", "GitHub", "https://github.com/x")]
        sources.history = [visit(1, "Git", "https://git-scm.com/", count: 50)]
        XCTAssertEqual(top("git", sources).id, "tab:a")
    }

    func testAFullAddressIsNeverReplaced() {
        var sources = CommandBarSources()
        sources.history = [visit(1, "Repo", "https://github.com/usun"), visit(2, "Bank", "https://apple.com.mn/")]
        XCTAssertEqual(top("github.com", sources).id, "go:https://github.com")
        XCTAssertEqual(top("apple.com", sources).id, "go:https://apple.com")
        XCTAssertEqual(top("https://git", sources).id?.hasPrefix("history:") ?? false, false)
        // "github.co" is an address too, but its last word goes on.
        XCTAssertEqual(top("github.co", sources).suffix, "m")
        sources.history.append(visit(3, "Co", "https://github.co/"))
        XCTAssertEqual(top("github.co", sources).id, "go:https://github.co")
    }

    func testDeletingTheCompletionKeepsWhatWasTyped() {
        var sources = CommandBarSources()
        sources.history = [visit(1, "Repo", "https://github.com/usun")]
        XCTAssertEqual(top("github.co", sources, completes: false).id, "go:https://github.co")
        XCTAssertEqual(top("git", sources, completes: false, searchFirst: true).id?.hasPrefix("search:"), true)
    }

    func testSearchFirstOnlyGivesWayToACompletion() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("a", "My weather", "https://w.com/")]
        XCTAssertEqual(top("weather", sources, searchFirst: true).id?.hasPrefix("search:"), true)
        XCTAssertEqual(top("my w", sources, searchFirst: true).id, "tab:a")
        XCTAssertEqual(top("weather", sources).id, "tab:a", "the command bar's order")
    }

    func testBlankTabsAndSearchesFillInNothing() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("a", "", "about:blank")]
        XCTAssertNil(top("ne", sources).suffix)
        XCTAssertNil(top("abo", sources).suffix)
    }

    func testDiacriticsCompleteLetterByLetter() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("m", "München Wetter", "https://wetter.de/")]
        XCTAssertEqual(top("munch", sources).suffix, "en Wetter")
    }
}
