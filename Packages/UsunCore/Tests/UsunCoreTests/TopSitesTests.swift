import XCTest
@testable import UsunCore

final class TopSitesTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func makeStore() throws -> BrowserStore {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        _ = try store.profilesCreatingDefault()
        try store.insertProfile(ProfileRecord(id: "p-0000work", name: "Work", icon: "💼", color: "#6366ff", position: 1))
        return store
    }

    private func visit(_ store: BrowserStore, _ url: String, times: Int, profile: String = "personal", title: String = "") throws {
        for i in 0..<times {
            try store.history.recordVisit(profileID: profile, url: url, title: title, at: t0 + Double(i))
        }
    }

    func testMostVisitedComesFirstOnePerSite() throws {
        let store = try makeStore()
        try visit(store, "https://github.com/", times: 5, title: "GitHub")
        try visit(store, "https://github.com/usun", times: 9)
        try visit(store, "https://www.youtube.com/", times: 7, title: "YouTube")
        try visit(store, "https://news.ycombinator.com/", times: 2)
        try visit(store, "https://other.dev/", times: 20, profile: "p-0000work")

        let sites = try store.history.topSites(profileID: "personal", limit: 8)
        XCTAssertEqual(sites.map(\.host), ["github.com", "youtube.com", "news.ycombinator.com"])
        XCTAssertEqual(sites[0].url, "https://github.com/usun", "a site's most visited page")
        XCTAssertEqual(sites[1].title, "YouTube")
    }

    func testOnlyWebPagesAndTheLimit() throws {
        let store = try makeStore()
        try visit(store, "file:///Users/me/a.html", times: 9)
        for i in 0..<10 { try visit(store, "https://site\(i).dev/", times: 1) }
        let sites = try store.history.topSites(profileID: "personal", limit: 4)
        XCTAssertEqual(sites.count, 4)
        XCTAssertTrue(sites.allSatisfy { $0.url.hasPrefix("https://") })
    }

    func testNamesComeFromTheHostWhenThereIsNoTitle() {
        XCTAssertEqual(TopSite.name(host: "news.ycombinator.com"), "Ycombinator")
        XCTAssertEqual(TopSite.name(host: "github.com"), "Github")
        XCTAssertEqual(TopSite.name(host: "localhost"), "Localhost")
    }
}
