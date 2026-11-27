import XCTest
@testable import UsunCore

final class ImporterTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func makeStore() throws -> BrowserStore {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        _ = try store.profilesCreatingDefault()
        return store
    }

    private func makeImporter(_ store: BrowserStore) -> Importer {
        let now = now
        return Importer(store: store, now: { now })
    }

    private func count(_ table: String, in store: BrowserStore) throws -> Int64? {
        try store.database.query("SELECT count(*) AS n FROM \(table)").first?.integer("n")
    }

    func testEachImportedProfileBecomesANewProfile() throws {
        let store = try makeStore()
        let summary = makeImporter(store).run([
            ImportedProfile(name: "Work", icon: "💼", color: "#123456"),
            ImportedProfile(name: "Chrome – Galt"),
            ImportedProfile(name: "  "),
            ImportedProfile(name: "Half", icon: "", color: "#abcdef"),
        ])

        let profiles = try store.profiles()
        XCTAssertEqual(profiles.map(\.name), ["Personal", "Work", "Chrome – Galt", "Imported Profile", "Half"])
        XCTAssertEqual(profiles.map(\.position), [0, 1, 2, 3, 4])
        // Personal has ⚡ and #00c2ff: the suggestions go on from there, and each one sees
        // the profiles created before it in the same run.
        XCTAssertEqual(profiles.map(\.icon), ["⚡", "💼", "🪐", "🔥", "💰"])
        XCTAssertEqual(profiles.map(\.color), ["#00c2ff", "#123456", "#6366ff", "#8b5cf6", "#abcdef"])

        let created = profiles.dropFirst()
        XCTAssertEqual(Set(created.map(\.id)).count, 4)
        for profile in created {
            XCTAssertTrue(profile.id.hasPrefix("p-") && profile.id.count == 10, profile.id)
            XCTAssertTrue(AppPaths.isValidProfileID(profile.id))
        }
        XCTAssertEqual(summary.profiles.map(\.profileID), created.map(\.id))
        XCTAssertEqual(summary.profiles.map(\.name), ["Work", "Chrome – Galt", "Imported Profile", "Half"])
        XCTAssertEqual(summary.profiles.flatMap(\.problems), [])
    }

    func testProfilesCanBeImportedOneAtATime() throws {
        let store = try makeStore()
        let importer = makeImporter(store)
        let work = importer.run(ImportedProfile(name: "Work", tabs: [ImportedTab(url: "https://usun.dev/")]))
        let chrome = importer.run(ImportedProfile(name: "Chrome – Galt"))
        let profiles = try store.profiles()
        XCTAssertEqual(profiles.map(\.name), ["Personal", "Work", "Chrome – Galt"])
        XCTAssertEqual(profiles.map(\.icon), ["⚡", "🪐", "🔥"], "each one sees the profiles created before it")
        XCTAssertEqual([work.profileID, chrome.profileID], profiles.dropFirst().map(\.id))
        XCTAssertEqual(work.tabs, 1)
        XCTAssertEqual(try store.openTabs(profileID: work.profileID).first?.created, now)
    }

    func testPositionsFollowTheExistingProfilesEvenWithGaps() throws {
        let store = try makeStore()
        try store.insertProfile(ProfileRecord(id: "p-0000work", name: "Work", icon: "💼", color: "#6366ff", position: 5))
        let summary = makeImporter(store).run([ImportedProfile(name: "New")])
        let created = try XCTUnwrap(try store.profiles().first { $0.id == summary.profiles[0].profileID })
        XCTAssertEqual(created.position, 6)
    }

    func testTabsGoToPinnedAndTodayInOrder() throws {
        let store = try makeStore()
        let summary = makeImporter(store).run([ImportedProfile(name: "Work", tabs: [
            ImportedTab(url: "https://today-1.example/", title: "T1", lastActive: now - 3600),
            ImportedTab(url: "https://pinned-1.example/", title: "P1", customTitle: "Mine", isPinned: true),
            ImportedTab(url: "https://today-2.example/", title: "T2"),
            ImportedTab(url: "https://pinned-2.example/", title: "P2", isPinned: true, lastActive: now - 60),
            ImportedTab(url: "chrome://settings/", title: "Settings"),
        ])])
        let id = summary.profiles[0].profileID
        XCTAssertEqual(summary.profiles[0].tabs, 4, "only web and file pages become tabs")

        let tabs = try store.openTabs(profileID: id)
        XCTAssertEqual(tabs.map(\.url), [
            "https://pinned-1.example/", "https://pinned-2.example/", "https://today-1.example/", "https://today-2.example/",
        ])
        XCTAssertEqual(tabs.map(\.section), [.pinned, .pinned, .today, .today])
        XCTAssertEqual(tabs.map(\.position), [0, 1, 0, 1])
        XCTAssertEqual(tabs.map(\.title), ["P1", "P2", "T1", "T2"])
        XCTAssertEqual(tabs.map(\.customTitle), ["Mine", nil, nil, nil])
        XCTAssertEqual(tabs.map(\.lastActive), [now, now - 60, now - 3600, now])
        XCTAssertEqual(tabs.map(\.created), [now, now, now, now])
        XCTAssertEqual(tabs.map(\.profileID), [id, id, id, id])
        XCTAssertEqual(Set(tabs.map(\.id)).count, 4)
    }

    func testBookmarksAreAddedOncePerURL() throws {
        let store = try makeStore()
        let created = now - 86_400
        let summary = makeImporter(store).run([ImportedProfile(name: "Work", bookmarks: [
            ImportedBookmark(url: "https://usun.dev/", title: "Usun", created: created),
            ImportedBookmark(url: "https://swift.org/", title: "Swift"),
            ImportedBookmark(url: "https://usun.dev/", title: "Usun again", created: now),
            ImportedBookmark(url: "javascript:alert(1)", title: "Bookmarklet"),
        ])])
        let id = summary.profiles[0].profileID
        XCTAssertEqual(summary.profiles[0].bookmarks, 2)

        let bookmarks = try store.bookmarks.all(profileID: id)
        XCTAssertEqual(bookmarks.map(\.url), ["https://swift.org/", "https://usun.dev/"], "newest first")
        XCTAssertEqual(bookmarks.map(\.title), ["Swift", "Usun again"])
        XCTAssertEqual(bookmarks.map(\.created), [now, created])
    }

    func testHistoryIsImported() throws {
        let store = try makeStore()
        let summary = makeImporter(store).run([ImportedProfile(name: "Work", history: [
            ImportedVisit(url: "https://usun.dev/", title: "Usun", visitCount: 4, lastVisit: now - 60),
            ImportedVisit(url: "about:blank", title: "", lastVisit: now),
        ])])
        let id = summary.profiles[0].profileID
        XCTAssertEqual(summary.profiles[0].history, 1)
        let entry = try XCTUnwrap(try store.history.entry(profileID: id, url: "https://usun.dev/"))
        XCTAssertEqual(entry.visitCount, 4)
        XCTAssertEqual(entry.lastVisit, now - 60)
        XCTAssertEqual(try store.history.search(profileID: id, query: "usun", limit: 5).count, 1)
    }

    func testCookiesAndPasswordsAreOnlyCounted() throws {
        let store = try makeStore()
        let summary = makeImporter(store).run([ImportedProfile(
            name: "Work",
            cookies: [ImportedCookie(host: ".example.com", name: "sid", value: "secret"),
                      ImportedCookie(host: "a.example", name: "a", value: "1")],
            savedPasswordCount: 12
        )])
        XCTAssertEqual(summary.profiles, [ImportSummary.Profile(
            profileID: summary.profiles[0].profileID, name: "Work", cookiesFound: 2, savedPasswords: 12
        )])
    }

    private var fullProfile: ImportedProfile {
        ImportedProfile(
            name: "Work",
            tabs: [ImportedTab(url: "https://tab.example/", title: "Tab")],
            bookmarks: [ImportedBookmark(url: "https://bookmark.example/", title: "Bookmark")],
            history: [ImportedVisit(url: "https://visit.example/", title: "Visit", lastVisit: now)]
        )
    }

    func testAFailingStepIsReportedAndTheRestStillRuns() throws {
        let store = try makeStore()
        try store.database.execute("DROP TABLE bookmarks")
        let summary = makeImporter(store).run([fullProfile, ImportedProfile(name: "Second")])

        let first = summary.profiles[0]
        XCTAssertEqual(first.problems.count, 1)
        XCTAssertTrue(first.problems[0].hasPrefix("Bookmarks could not be imported: "), first.problems[0])
        XCTAssertEqual(first.bookmarks, 0)
        XCTAssertEqual(first.tabs, 1)
        XCTAssertEqual(first.history, 1)
        XCTAssertEqual(try store.openTabs(profileID: first.profileID).map(\.url), ["https://tab.example/"])
        XCTAssertNotNil(try store.history.entry(profileID: first.profileID, url: "https://visit.example/"))
        XCTAssertEqual(try store.profiles().map(\.name), ["Personal", "Work", "Second"])
        XCTAssertEqual(summary.profiles[1].problems, [], "nothing to import, nothing to fail")
    }

    func testAFailingHistoryLeavesTheBookmarks() throws {
        let store = try makeStore()
        try store.database.execute("DROP TABLE history")
        let first = makeImporter(store).run([fullProfile]).profiles[0]
        XCTAssertEqual(first.problems.count, 1)
        XCTAssertTrue(first.problems[0].hasPrefix("History could not be imported: "), first.problems[0])
        XCTAssertEqual(first.history, 0)
        XCTAssertEqual(first.bookmarks, 1)
        XCTAssertEqual(try store.bookmarks.all(profileID: first.profileID).map(\.url), ["https://bookmark.example/"])
    }

    func testAProfileThatCannotBeCreatedIsReportedAndLeavesNothing() throws {
        let store = try makeStore()
        try store.database.execute("DROP TABLE tabs")
        let summary = makeImporter(store).run([fullProfile])

        let first = summary.profiles[0]
        XCTAssertEqual(first.profileID, "", "there is no such profile")
        XCTAssertEqual(first.name, "Work")
        XCTAssertEqual(first.problems.count, 1)
        XCTAssertTrue(first.problems[0].hasPrefix("The profile could not be created: "), first.problems[0])
        XCTAssertEqual([first.tabs, first.bookmarks, first.history], [0, 0, 0])
        XCTAssertEqual(try store.profiles().map(\.name), ["Personal"], "the profile row is rolled back with its tabs")
        XCTAssertEqual(try count("bookmarks", in: store), 0)
        XCTAssertEqual(try count("history", in: store), 0)
    }

    func testExistingProfilesAndTheirDataAreUntouched() throws {
        let store = try makeStore()
        let tab = TabRecord(profileID: "personal", url: "https://mine.example/", title: "Mine", lastActive: now, created: now)
        try store.replaceOpenTabs(profileID: "personal", with: [tab])
        try store.bookmarks.add(BookmarkRecord(profileID: "personal", url: "https://bookmark.example/", title: "Mine", created: now))
        try store.history.recordVisit(profileID: "personal", url: "https://visit.example/", title: "Mine", at: now - 5)
        let before = try store.profiles()

        let summary = makeImporter(store).run([fullProfile, fullProfile])
        XCTAssertEqual(summary.profiles.count, 2)
        XCTAssertNotEqual(summary.profiles[0].profileID, summary.profiles[1].profileID, "importing twice makes two profiles")

        XCTAssertEqual(Array(try store.profiles().prefix(1)), before)
        XCTAssertEqual(try store.openTabs(profileID: "personal"), [tab])
        XCTAssertEqual(try store.bookmarks.all(profileID: "personal").map(\.title), ["Mine"])
        let visit = try XCTUnwrap(try store.history.entry(profileID: "personal", url: "https://visit.example/"))
        XCTAssertEqual([visit.title, "\(visit.visitCount)"], ["Mine", "1"])
        XCTAssertEqual(visit.lastVisit, now - 5)
        XCTAssertEqual(makeImporter(store).run([]), ImportSummary(profiles: []))
    }
}
