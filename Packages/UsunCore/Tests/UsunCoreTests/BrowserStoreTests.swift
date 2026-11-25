import XCTest
@testable import UsunCore

final class BrowserStoreTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000.25)

    private func makeStore() throws -> BrowserStore {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        _ = try store.profilesCreatingDefault()
        return store
    }

    private func tab(_ id: String, _ section: TabSection, _ position: Int, profile: String = "personal") -> TabRecord {
        TabRecord(id: id, profileID: profile, section: section, position: position,
                  url: "https://example.com/\(id)", title: "Title \(id)", lastActive: t0, created: t0)
    }

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testFreshStoreIsAtSchemaVersion1() throws {
        XCTAssertEqual(try makeStore().database.userVersion(), 1)
    }

    func testDefaultProfileIsCreatedOnlyOnce() throws {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        XCTAssertEqual(try store.profilesCreatingDefault(), [.firstProfile])
        XCTAssertEqual(try store.profilesCreatingDefault(), [.firstProfile])
        XCTAssertEqual(try store.profiles().count, 1)
        XCTAssertEqual(ProfileRecord.firstProfile.id, "personal", "keeps Plan 1's data folder")
    }

    func testOpenTabsComeBackInSidebarOrderWithAllFields() throws {
        let store = try makeStore()
        var renamed = tab("a", .today, 0)
        renamed.customTitle = "My name"
        let tabs = [tab("b", .today, 1), tab("p", .pinned, 0), renamed]

        try store.replaceOpenTabs(profileID: "personal", with: tabs)
        let loaded = try store.openTabs(profileID: "personal")

        XCTAssertEqual(loaded.map(\.id), ["p", "a", "b"])
        XCTAssertEqual(loaded[1], renamed, "every field, including dates, round-trips")
        XCTAssertNil(loaded[0].customTitle)
    }

    func testReplaceKeepsArchivedTabs() throws {
        let store = try makeStore()
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0), tab("b", .today, 1)])
        try store.archive(tab("a", .today, 0))

        try store.replaceOpenTabs(profileID: "personal", with: [tab("b", .today, 0)])

        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["b"])
        XCTAssertEqual(try store.archivedTabs(profileID: "personal").map(\.id), ["a"])
        XCTAssertEqual(try store.archivedTabs(profileID: "personal")[0].section, .archived)
    }

    func testArchiveTakesTheTabOutOfOpenTabs() throws {
        let store = try makeStore()
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0)])
        try store.archive(tab("a", .today, 0))
        XCTAssertEqual(try store.openTabs(profileID: "personal"), [])
    }

    func testSettingsCanBeSetReadAndDeleted() throws {
        let store = try makeStore()
        XCTAssertNil(try store.setting("k"))
        try store.setSetting("k", to: "v1")
        try store.setSetting("k", to: "v2")
        XCTAssertEqual(try store.setting("k"), "v2")
        try store.setSetting("k", to: nil)
        XCTAssertNil(try store.setting("k"))
    }

    func testTabsNeedAnExistingProfile() throws {
        let store = try makeStore()
        XCTAssertThrowsError(try store.replaceOpenTabs(profileID: "nobody", with: [tab("x", .today, 0, profile: "nobody")]))
    }

    func testOpenReusesAnExistingFile() throws {
        let file = try tempDir().appendingPathComponent("app.sqlite")
        do {
            let (store, recovered) = try BrowserStore.open(at: file)
            XCTAssertFalse(recovered)
            _ = try store.profilesCreatingDefault()
            try store.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0)])
        }
        let (again, recovered) = try BrowserStore.open(at: file)
        XCTAssertFalse(recovered)
        XCTAssertEqual(try again.openTabs(profileID: "personal").map(\.id), ["a"])
    }

    func testOpenMovesACorruptFileAsideAndStartsFresh() throws {
        let file = try tempDir().appendingPathComponent("app.sqlite")
        try Data(repeating: 0x41, count: 4096).write(to: file)

        let (store, recovered) = try BrowserStore.open(at: file)

        XCTAssertTrue(recovered)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path + ".bak"))
        XCTAssertEqual(try store.profilesCreatingDefault(), [.firstProfile])
    }
}
