import XCTest
@testable import UsunCore

/// Schema v5 (Plan 4): splits.
final class SchemaV5Tests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000.5)

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    /// The v4 schema as Plan 2C left it (frozen here).
    private static let v4Schema = """
        CREATE TABLE profiles (
          id TEXT PRIMARY KEY, name TEXT NOT NULL, icon TEXT NOT NULL, color TEXT NOT NULL,
          position INTEGER NOT NULL,
          appearance TEXT NOT NULL DEFAULT 'dark' CHECK (appearance IN ('light', 'dark')),
          intensity REAL NOT NULL DEFAULT 0.25,
          grain REAL NOT NULL DEFAULT 0.3
        );
        CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE folders (
          id TEXT PRIMARY KEY,
          profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
          parent_id TEXT REFERENCES folders(id) ON DELETE CASCADE,
          title TEXT NOT NULL, position INTEGER NOT NULL,
          is_open INTEGER NOT NULL DEFAULT 1 CHECK (is_open IN (0, 1))
        );
        CREATE TABLE tabs (
          id TEXT PRIMARY KEY,
          profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
          section TEXT NOT NULL CHECK (section IN ('favorite', 'pinned', 'today', 'archived')),
          position INTEGER NOT NULL, url TEXT NOT NULL, title TEXT NOT NULL, custom_title TEXT,
          last_active REAL NOT NULL, created REAL NOT NULL,
          folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL
        );
        CREATE INDEX tabs_by_profile ON tabs (profile_id, section, position);
        CREATE TABLE history (
          id INTEGER PRIMARY KEY,
          profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
          url TEXT NOT NULL, title TEXT NOT NULL, visit_count INTEGER NOT NULL, last_visit REAL NOT NULL,
          UNIQUE (profile_id, url)
        );
        CREATE TABLE bookmarks (
          id TEXT PRIMARY KEY,
          profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
          url TEXT NOT NULL, title TEXT NOT NULL, created REAL NOT NULL,
          UNIQUE (profile_id, url)
        );
        PRAGMA user_version = 4;
        """

    func testAV4DatabaseMigratesToV5KeepingEverything() throws {
        let file = try tempDir().appendingPathComponent("app.sqlite")
        do {
            let db = try Database(path: file.path)
            try db.execute(Self.v4Schema)
            try db.execute("""
                INSERT INTO profiles (id, name, icon, color, position, appearance) VALUES ('personal', 'Personal', '⚡', '#00c2ff', 0, 'light');
                INSERT INTO folders VALUES ('F', 'personal', NULL, 'Work', 0, 0);
                INSERT INTO tabs VALUES ('t1', 'personal', 'pinned', 0, 'https://a.example/', 'A', NULL, 10, 10, 'F');
                INSERT INTO tabs VALUES ('t2', 'personal', 'today', 0, 'https://b.example/', 'B', 'Bee', 20, 20, NULL);
                INSERT INTO tabs VALUES ('t3', 'personal', 'archived', 0, 'https://c.example/', 'C', NULL, 30, 30, NULL);
                INSERT INTO settings VALUES ('selectedTab.personal', 't2');
                INSERT INTO history (profile_id, url, title, visit_count, last_visit) VALUES ('personal', 'https://a.example/', 'A', 2, 5);
                INSERT INTO bookmarks VALUES ('b1', 'personal', 'https://a.example/', 'A', 5);
                """)
        }
        let (store, backup) = try BrowserStore.open(at: file)
        XCTAssertNil(backup)
        XCTAssertEqual(try store.database.userVersion(), BrowserStore.schemaVersion)
        let open = try store.openTabs(profileID: "personal")
        XCTAssertEqual(open.map(\.id), ["t1", "t2"])
        XCTAssertEqual(open[0].folderID, "F")
        XCTAssertEqual(open[1].customTitle, "Bee")
        XCTAssertTrue(open.allSatisfy { $0.splitID == nil })
        XCTAssertEqual(try store.archivedTabs(profileID: "personal").map(\.id), ["t3"])
        XCTAssertEqual(try store.folders(profileID: "personal").map(\.title), ["Work"])
        XCTAssertEqual(try store.profiles().first?.appearance, .light)
        XCTAssertEqual(try store.setting("selectedTab.personal"), "t2")
        XCTAssertEqual(try store.splits(profileID: "personal"), [])
        XCTAssertEqual(try store.bookmarks.isBookmarked(profileID: "personal", url: "https://a.example/"), true)
    }

    private func indexes(on table: String, in database: Database) throws -> Set<String> {
        Set(try database.query("PRAGMA index_list(\(table))").compactMap { $0.text("name") })
    }

    func testTabsAreIndexedBySplitAfterMigratingFromV4() throws {
        let file = try tempDir().appendingPathComponent("app.sqlite")
        do {
            let db = try Database(path: file.path)
            try db.execute(Self.v4Schema)
        }
        let (store, _) = try BrowserStore.open(at: file)
        XCTAssertTrue(try indexes(on: "tabs", in: store.database).contains("tabs_by_split"))
    }

    func testAFreshStoreIndexesTabsBySplit() throws {
        let (store, _) = try BrowserStore.open(at: try tempDir().appendingPathComponent("app.sqlite"))
        XCTAssertTrue(try indexes(on: "tabs", in: store.database).contains("tabs_by_split"))
        XCTAssertTrue(try indexes(on: "tabs", in: try self.store().database).contains("tabs_by_split"), "in memory")
    }

    private func store() throws -> BrowserStore {
        let store = try BrowserStore(database: try Database(path: ":memory:"))
        try store.insertProfile(ProfileRecord.firstProfile)
        return store
    }

    private func tab(_ id: String, _ section: TabSection = .today, _ position: Int = 0, split: String? = nil) -> TabRecord {
        TabRecord(id: id, profileID: "personal", section: section, position: position,
                  url: "https://example.com/\(id)", lastActive: t0, created: t0, splitID: split)
    }

    func testSplitsAreSavedAndReadWithTheirTabs() throws {
        let store = try store()
        let layout = SplitLayout.split(.row, [.pane("b"), .split(.column, [.pane("a"), .pane("c")], [0.4, 0.6])], [0.3, 0.7])
        let split = SplitRecord(id: "s1", profileID: "personal", layout: layout, focusedTabID: "c")
        let tabs = [tab("a", .today, 0, split: "s1"), tab("b", .today, 0, split: "s1"), tab("c", .today, 0, split: "s1"), tab("d", .today, 1)]
        try store.replaceOpenTabs(profileID: "personal", with: tabs, folders: [], splits: [split])
        XCTAssertEqual(try store.splits(profileID: "personal"), [split])
        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.splitID), ["s1", "s1", "s1", nil])

        // A new snapshot without the split removes it and its tabs' links.
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a"), tab("b", .today, 1)], folders: [], splits: [])
        XCTAssertEqual(try store.splits(profileID: "personal"), [])
        XCTAssertTrue(try store.openTabs(profileID: "personal").allSatisfy { $0.splitID == nil })
    }

    func testArchivingTakesATabOutOfItsSplit() throws {
        let store = try store()
        let split = SplitRecord(id: "s1", profileID: "personal", layout: .split(.row, [.pane("a"), .pane("b"), .pane("c")], [0.4, 0.3, 0.3]))
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a", split: "s1"), tab("b", split: "s1"), tab("c", split: "s1")],
                                  folders: [], splits: [split])
        var shrunk = split
        shrunk.layout = .split(.row, [.pane("a"), .pane("b")], [0.5, 0.5])
        try store.archive([tab("c", split: "s1")], keepingOpen: [tab("a", split: "s1"), tab("b", split: "s1")],
                          folders: [], splits: [shrunk], profileID: "personal")
        XCTAssertEqual(try store.archivedTabs(profileID: "personal").map(\.splitID), [nil])
        XCTAssertEqual(try store.splits(profileID: "personal"), [shrunk])
    }

    func testAnUnreadableLayoutBecomesARowOfItsTabs() throws {
        let store = try store()
        let split = SplitRecord(id: "s1", profileID: "personal", layout: .split(.row, [.pane("a"), .pane("b")], [0.5, 0.5]))
        try store.replaceOpenTabs(profileID: "personal", with: [tab("b", .today, 1, split: "s1"), tab("a", .today, 0, split: "s1")],
                                  folders: [], splits: [split])
        try store.database.query("UPDATE splits SET layout = 'garbage'")
        XCTAssertEqual(try store.splits(profileID: "personal").first?.layout, SplitLayout.row(["a", "b"]))
    }

    /// A split's tabs share their lead's position; the snapshot writes them in reading
    /// order, and they are read back in that order (not by id).
    func testAnUnreadableLayoutFollowsReadingOrder() throws {
        let store = try store()
        let layout = SplitLayout.split(.row, [.pane("c"), .split(.column, [.pane("a"), .pane("b")], [0.5, 0.5])], [0.5, 0.5])
        let split = SplitRecord(id: "s1", profileID: "personal", layout: layout, focusedTabID: "a")
        let list = TabList([tab("a", split: "s1"), tab("b", split: "s1"), tab("c", split: "s1"), tab("d", .today, 1)],
                           splits: [split])
        XCTAssertEqual(list.all.map(\.id), ["c", "a", "b", "d"])
        try store.replaceOpenTabs(profileID: "personal", with: list.all, folders: list.folders, splits: list.splits)
        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["c", "a", "b", "d"])
        try store.database.query("UPDATE splits SET layout = 'garbage'")
        XCTAssertEqual(try store.splits(profileID: "personal").first?.layout, SplitLayout.row(["c", "a", "b"]))
    }

    func testARebuiltLayoutOnlyTakesTheProfilesOpenTabs() throws {
        let store = try store()
        let split = SplitRecord(id: "s1", profileID: "personal", layout: .split(.row, [.pane("a"), .pane("b")], [0.5, 0.5]))
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a", split: "s1"), tab("b", .today, 1, split: "s1")],
                                  folders: [], splits: [split])
        try store.archive([tab("z")], keepingOpen: [tab("a", split: "s1"), tab("b", .today, 1, split: "s1")],
                          folders: [], splits: [split], profileID: "personal")
        try store.database.query("UPDATE tabs SET split_id = 's1' WHERE id = 'z'")
        try store.database.query("UPDATE splits SET layout = 'garbage'")
        XCTAssertEqual(try store.splits(profileID: "personal").first?.layout, SplitLayout.row(["a", "b"]))
    }

    func testDeletingAProfileDeletesItsSplits() throws {
        let store = try store()
        let split = SplitRecord(id: "s1", profileID: "personal", layout: .split(.row, [.pane("a"), .pane("b")], [0.5, 0.5]))
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a", split: "s1"), tab("b", split: "s1")], folders: [], splits: [split])
        try store.deleteProfile(id: "personal")
        XCTAssertEqual(try store.database.query("SELECT COUNT(*) AS n FROM splits").first?.integer("n"), 0)
    }

    func testSplitChecks() {
        let split = SplitRecord(id: "s1", profileID: "personal", layout: .split(.row, [.pane("a"), .pane("b")], [0.5, 0.5]))
        XCTAssertNil(BrowserStore.splitProblem([split], tabs: [tab("a", split: "s1"), tab("b", split: "s1")], profileID: "personal"))
        XCTAssertNotNil(BrowserStore.splitProblem([split], tabs: [tab("a", split: "s1")], profileID: "personal"), "one tab")
        XCTAssertNotNil(BrowserStore.splitProblem([], tabs: [tab("a", split: "s1")], profileID: "personal"), "unknown split")
        XCTAssertNotNil(BrowserStore.splitProblem([split], tabs: [tab("a", .favorite, split: "s1"), tab("b", split: "s1")],
                                                  profileID: "personal"), "a favorite")
        XCTAssertNotNil(BrowserStore.splitProblem([split, split], tabs: [tab("a", split: "s1"), tab("b", split: "s1")],
                                                  profileID: "personal"), "duplicate ids")
        var other = split
        other.profileID = "p-other"
        XCTAssertNotNil(BrowserStore.splitProblem([other], tabs: [tab("a", split: "s1"), tab("b", split: "s1")], profileID: "personal"))
    }
}
