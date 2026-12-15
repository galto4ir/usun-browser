import XCTest
@testable import UsunCore

/// Schema v4 (Plan 2C): a real user's v3 database must keep everything.
final class SchemaV4Tests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000.25)

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    /// The v3 schema exactly as Plans 2A–5A created it (frozen here, so later changes to
    /// `BrowserStore` can't change what "a v3 database" means).
    private static let v3Schema = """
        CREATE TABLE profiles (
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          icon TEXT NOT NULL,
          color TEXT NOT NULL,
          position INTEGER NOT NULL
        );
        CREATE TABLE tabs (
          id TEXT PRIMARY KEY,
          profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
          section TEXT NOT NULL CHECK (section IN ('pinned', 'today', 'archived')),
          position INTEGER NOT NULL,
          url TEXT NOT NULL,
          title TEXT NOT NULL,
          custom_title TEXT,
          last_active REAL NOT NULL,
          created REAL NOT NULL
        );
        CREATE INDEX tabs_by_profile ON tabs (profile_id, section, position);
        CREATE TABLE settings (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL
        );
        CREATE TABLE history (
          id INTEGER PRIMARY KEY,
          profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
          url TEXT NOT NULL,
          title TEXT NOT NULL,
          visit_count INTEGER NOT NULL,
          last_visit REAL NOT NULL,
          UNIQUE (profile_id, url)
        );
        CREATE INDEX history_by_recency ON history (profile_id, last_visit DESC);
        CREATE VIRTUAL TABLE history_fts USING fts5(
          title, url, content='history', content_rowid='id', tokenize='trigram'
        );
        CREATE TRIGGER history_ai AFTER INSERT ON history BEGIN
          INSERT INTO history_fts (rowid, title, url) VALUES (new.id, new.title, new.url);
        END;
        CREATE TRIGGER history_ad AFTER DELETE ON history BEGIN
          INSERT INTO history_fts (history_fts, rowid, title, url) VALUES ('delete', old.id, old.title, old.url);
        END;
        CREATE TRIGGER history_au AFTER UPDATE OF title, url ON history BEGIN
          INSERT INTO history_fts (history_fts, rowid, title, url) VALUES ('delete', old.id, old.title, old.url);
          INSERT INTO history_fts (rowid, title, url) VALUES (new.id, new.title, new.url);
        END;
        CREATE TABLE bookmarks (
          id TEXT PRIMARY KEY,
          profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
          url TEXT NOT NULL,
          title TEXT NOT NULL,
          created REAL NOT NULL,
          UNIQUE (profile_id, url)
        );
        PRAGMA user_version = 3;
        """

    private func tab(
        _ id: String, _ profile: String, _ section: TabSection, _ position: Int, custom: String? = nil
    ) -> TabRecord {
        TabRecord(id: id, profileID: profile, section: section, position: position,
                  url: "https://\(id).example.com/page?q=1", title: "Title \(id)", customTitle: custom,
                  lastActive: t0.addingTimeInterval(Double(position)), created: t0)
    }

    private var v3Tabs: [TabRecord] {
        [
            tab("p1", "personal", .pinned, 0), tab("p2", "personal", .pinned, 1, custom: "Mail"),
            tab("t1", "personal", .today, 0), tab("t2", "personal", .today, 1),
            tab("a1", "personal", .archived, 0),
            tab("wp", "p-0000work", .pinned, 0), tab("wt", "p-0000work", .today, 0, custom: "Docs"),
            tab("wa", "p-0000work", .archived, 0),
        ]
    }

    /// A v3 file with data in every table, written with raw SQL as v3 would have.
    private func makeV3Database(at url: URL) throws {
        let db = try Database(path: url.path)
        _ = try db.query("PRAGMA journal_mode = WAL")
        try db.execute(Self.v3Schema)
        try db.execute("""
            INSERT INTO profiles VALUES ('personal', 'Personal', '⚡', '#00c2ff', 0);
            INSERT INTO profiles VALUES ('p-0000work', 'Work', '💼', '#6366ff', 1);
            INSERT INTO settings VALUES ('currentProfile', 'p-0000work');
            INSERT INTO settings VALUES ('selectedTab.personal', 't1');
            INSERT INTO settings VALUES ('searchEngine', 'duckduckgo');
            INSERT INTO history (profile_id, url, title, visit_count, last_visit)
              VALUES ('personal', 'https://alpha.example/', 'Alpha Page', 3, 100);
            INSERT INTO history (profile_id, url, title, visit_count, last_visit)
              VALUES ('p-0000work', 'https://beta.example/', 'Beta Board', 7, 200);
            INSERT INTO bookmarks VALUES ('b1', 'personal', 'https://alpha.example/', 'Alpha', 50);
            INSERT INTO bookmarks VALUES ('b2', 'p-0000work', 'https://beta.example/', 'Beta', 60);
            """)
        for tab in v3Tabs {
            try db.query(
                "INSERT INTO tabs VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                [.text(tab.id), .text(tab.profileID), .text(tab.section.rawValue), .integer(Int64(tab.position)),
                 .text(tab.url), .text(tab.title), tab.customTitle.map { .text($0) } ?? .null,
                 .real(tab.lastActive.timeIntervalSinceReferenceDate), .real(tab.created.timeIntervalSinceReferenceDate)]
            )
        }
    }

    func testAV3DatabaseMigratesToV4KeepingEverything() throws {
        let file = try tempDir().appendingPathComponent("app.sqlite")
        try makeV3Database(at: file)

        let (store, backup) = try BrowserStore.open(at: file)
        XCTAssertNil(backup, "a v3 file is not damaged")
        let db = store.database
        XCTAssertEqual(try db.userVersion(), BrowserStore.schemaVersion)

        // Profiles, with the theme defaults for existing profiles.
        let profiles = try store.profiles()
        XCTAssertEqual(profiles.map(\.id), ["personal", "p-0000work"])
        XCTAssertEqual(profiles.map(\.name), ["Personal", "Work"])
        XCTAssertEqual(profiles.map(\.icon), ["⚡", "💼"])
        XCTAssertEqual(profiles.map(\.color), ["#00c2ff", "#6366ff"])
        XCTAssertEqual(profiles.map(\.position), [0, 1])
        XCTAssertEqual(profiles.map(\.theme), [.existingProfile, .existingProfile])

        // Every tab, in every section, with every field.
        let expected = v3Tabs
        for profile in ["personal", "p-0000work"] {
            XCTAssertEqual(try store.openTabs(profileID: profile),
                           expected.filter { $0.profileID == profile && $0.section != .archived })
            XCTAssertEqual(try store.archivedTabs(profileID: profile),
                           expected.filter { $0.profileID == profile && $0.section == .archived })
        }
        XCTAssertEqual(Int(try db.query("SELECT COUNT(*) AS n FROM tabs").first?.integer("n") ?? 0), expected.count)

        // Settings.
        XCTAssertEqual(try store.setting(SettingKey.currentProfile), "p-0000work")
        XCTAssertEqual(try store.setting(SettingKey.selectedTab(profileID: "personal")), "t1")
        XCTAssertEqual(try store.setting(SettingKey.searchEngine), "duckduckgo")

        // History, with its full-text index.
        XCTAssertEqual(try store.history.entry(profileID: "personal", url: "https://alpha.example/")?.visitCount, 3)
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "alpha", limit: 5).map(\.url),
                       ["https://alpha.example/"])
        XCTAssertEqual(try store.history.search(profileID: "p-0000work", query: "board", limit: 5).map(\.visitCount),
                       [7])

        // Bookmarks.
        XCTAssertEqual(try store.bookmarks.all(profileID: "personal").map(\.id), ["b1"])
        XCTAssertEqual(try store.bookmarks.all(profileID: "p-0000work").map(\.title), ["Beta"])

        // The file is consistent.
        XCTAssertTrue(try db.integrityCheck())
        XCTAssertEqual(try db.query("PRAGMA foreign_key_check").count, 0)
        XCTAssertNoThrow(try db.execute("INSERT INTO history_fts(history_fts) VALUES('integrity-check')"))
        XCTAssertEqual(try db.query("PRAGMA foreign_keys").first?.integer("foreign_keys"), 1,
                       "foreign keys are on again after the migration")

        // Part 2: `tabs` was rebuilt with folders and favorites.
        XCTAssertEqual(try db.query("SELECT COUNT(*) AS n FROM tabs WHERE folder_id IS NOT NULL").first?.integer("n"), 0)
        XCTAssertEqual(try store.folders(profileID: "personal"), [])
        XCTAssertEqual(try db.query("SELECT name FROM sqlite_master WHERE type = 'index' AND name = 'tabs_by_profile'").count, 1)
        XCTAssertEqual(try db.query("SELECT name FROM sqlite_master WHERE name = 'tabs_new'").count, 0)
        var favorite = tab("fv", "personal", .favorite, 0)
        favorite.folderID = nil
        try store.replaceOpenTabs(profileID: "personal",
                                  with: [favorite] + expected.filter { $0.profileID == "personal" && $0.section != .archived })
        XCTAssertEqual(try store.openTabs(profileID: "personal").first, favorite, "the new section is accepted")

        // And it opens again as is.
        let (again, _) = try BrowserStore.open(at: file)
        XCTAssertEqual(try again.profiles(), profiles)
    }

    func testOrphanRowsAreRemovedAndTheMigrationGoesOn() throws {
        let file = try tempDir().appendingPathComponent("app.sqlite")
        try makeV3Database(at: file)
        do {
            // Rows whose profile is gone (only possible if foreign keys were off when they
            // were written): they must not keep the user's data from opening.
            let db = try Database(path: file.path)
            try db.execute("PRAGMA foreign_keys = OFF")
            try db.execute("""
                INSERT INTO tabs VALUES ('orphan', 'p-nobody00', 'today', 0, 'https://x/', '', NULL, 0, 0);
                INSERT INTO tabs VALUES ('orphan2', 'p-nobody00', 'pinned', 0, 'https://y/', '', NULL, 0, 0);
                INSERT INTO history (profile_id, url, title, visit_count, last_visit)
                  VALUES ('p-nobody00', 'https://orphan.example/', 'Orphan', 1, 300);
                """)
        }
        let (store, backup) = try BrowserStore.open(at: file)
        XCTAssertNil(backup)
        let db = store.database
        XCTAssertEqual(try db.userVersion(), BrowserStore.schemaVersion)
        XCTAssertEqual(try db.query("SELECT id FROM tabs WHERE id LIKE 'orphan%'").count, 0, "the orphans are gone")
        XCTAssertEqual(try db.query("SELECT id FROM history WHERE profile_id = 'p-nobody00'").count, 0)
        XCTAssertEqual(try db.query("PRAGMA foreign_key_check").count, 0)
        XCTAssertNoThrow(try db.execute("INSERT INTO history_fts(history_fts) VALUES('integrity-check')"))

        // Everything else is there.
        XCTAssertEqual(try store.profiles().map(\.id), ["personal", "p-0000work"])
        for profile in ["personal", "p-0000work"] {
            XCTAssertEqual(try store.openTabs(profileID: profile),
                           v3Tabs.filter { $0.profileID == profile && $0.section != .archived })
            XCTAssertEqual(try store.archivedTabs(profileID: profile),
                           v3Tabs.filter { $0.profileID == profile && $0.section == .archived })
        }
        XCTAssertEqual(try store.history.entry(profileID: "personal", url: "https://alpha.example/")?.visitCount, 3)
        XCTAssertEqual(try store.history.entry(profileID: "p-0000work", url: "https://beta.example/")?.visitCount, 7)
        XCTAssertEqual(try store.bookmarks.all(profileID: "personal").map(\.id), ["b1"])
        XCTAssertEqual(try store.setting(SettingKey.currentProfile), "p-0000work")
    }

    func testAFailedMigrationLeavesTheV3FileAsItWas() throws {
        let file = try tempDir().appendingPathComponent("app.sqlite")
        try makeV3Database(at: file)
        do {
            // A table in the way of the rebuild of `tabs`: that step fails, after the theme
            // columns were added, and everything must be undone.
            let db = try Database(path: file.path)
            try db.execute("CREATE TABLE tabs_new (x INTEGER)")
        }
        XCTAssertThrowsError(try BrowserStore.open(at: file))
        let db = try Database(path: file.path)
        XCTAssertEqual(try db.userVersion(), 3)
        XCTAssertEqual(try db.query("SELECT COUNT(*) AS n FROM tabs").first?.integer("n"), Int64(v3Tabs.count))
        XCTAssertFalse(try db.query("PRAGMA table_info(profiles)").contains { $0.text("name") == "appearance" })
        XCTAssertEqual(try db.query("SELECT name FROM sqlite_master WHERE name = 'folders'").count, 0)
    }

    // MARK: Folders and favorites (part 2)

    private func folder(_ id: String, _ profile: String = "personal", in parent: String? = nil, _ position: Int = 0) -> FolderRecord {
        FolderRecord(id: id, profileID: profile, parentID: parent, title: "Folder \(id)", position: position, isOpen: id != "G")
    }

    private func storeWithTwoProfiles() throws -> BrowserStore {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        _ = try store.profilesCreatingDefault()
        try store.insertProfile(ProfileRecord(id: "p-0000work", name: "Work", icon: "💼", color: "#6366ff", position: 1))
        return store
    }

    private var treeTabs: [TabRecord] {
        var inF = tab("f0", "personal", .pinned, 0)
        inF.folderID = "F"
        var inG = tab("g0", "personal", .pinned, 0)
        inG.folderID = "G"
        return [tab("fav", "personal", .favorite, 0), tab("p0", "personal", .pinned, 0), inF, inG,
                tab("t0", "personal", .today, 0)]
    }

    private var treeFolders: [FolderRecord] {
        // Children listed before their parents: the store must insert parents first.
        [folder("G", in: "F", 1), folder("F", in: nil, 1)]
    }

    func testReplaceOpenTabsSavesTabsAndFoldersTogether() throws {
        let store = try storeWithTwoProfiles()
        try store.replaceOpenTabs(profileID: "personal", with: treeTabs, folders: treeFolders)

        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["fav", "p0", "f0", "g0", "t0"])
        XCTAssertEqual(try store.openTabs(profileID: "personal").first { $0.id == "g0" }?.folderID, "G")
        XCTAssertEqual(Set(try store.folders(profileID: "personal")), Set(treeFolders))
        XCTAssertEqual(try store.folders(profileID: "personal").map(\.id), ["F", "G"], "parents first")
        XCTAssertEqual(try store.folders(profileID: "p-0000work"), [])

        let list = TabList(try store.openTabs(profileID: "personal"), folders: try store.folders(profileID: "personal"))
        XCTAssertEqual(list.pinned.map(\.id), ["p0", "f0", "g0"])
        XCTAssertEqual(list.favorites.map(\.id), ["fav"])

        // Saving again replaces the folders: one is gone, its tab with it.
        try store.replaceOpenTabs(profileID: "personal", with: treeTabs.filter { $0.id != "g0" },
                                  folders: [folder("F", in: nil, 1)])
        XCTAssertEqual(try store.folders(profileID: "personal").map(\.id), ["F"])
        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["fav", "p0", "f0", "t0"])
        XCTAssertEqual(try store.database.query("PRAGMA foreign_key_check").count, 0)
    }

    func testAFailedReplaceChangesNeitherTabsNorFolders() throws {
        let store = try storeWithTwoProfiles()
        try store.replaceOpenTabs(profileID: "personal", with: treeTabs, folders: treeFolders)
        try store.replaceOpenTabs(profileID: "p-0000work", with: [tab("w", "p-0000work", .today, 0)])

        // "w" is the other profile's tab, so the save fails after the folders were replaced.
        XCTAssertThrowsError(try store.replaceOpenTabs(
            profileID: "personal", with: [tab("w", "personal", .today, 0)], folders: [folder("N")]
        ))
        XCTAssertEqual(Set(try store.folders(profileID: "personal")), Set(treeFolders))
        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["fav", "p0", "f0", "g0", "t0"])
    }

    func testTheOldReplaceKeepsTheFolders() throws {
        let store = try storeWithTwoProfiles()
        try store.replaceOpenTabs(profileID: "personal", with: treeTabs, folders: treeFolders)
        try store.replaceOpenTabs(profileID: "personal", with: treeTabs.filter { $0.id != "f0" })
        XCTAssertEqual(Set(try store.folders(profileID: "personal")), Set(treeFolders))
        XCTAssertEqual(try store.openTabs(profileID: "personal").first { $0.id == "g0" }?.folderID, "G")

        // A tab can't be put in a folder the profile doesn't have.
        var elsewhere = tab("x", "personal", .pinned, 0)
        elsewhere.folderID = "nope"
        XCTAssertThrowsError(try store.replaceOpenTabs(profileID: "personal", with: [elsewhere])) { error in
            XCTAssertEqual(error as? BrowserStoreError, .noSuchFolder("nope"))
        }
        try store.replaceOpenTabs(profileID: "p-0000work", with: [], folders: [folder("W", "p-0000work")])
        elsewhere.folderID = "W"
        XCTAssertThrowsError(try store.replaceOpenTabs(profileID: "personal", with: [elsewhere]),
                             "another profile's folder is not this profile's")
        XCTAssertEqual(try store.openTabs(profileID: "personal").count, 4, "unchanged")
    }

    func testArchivingATabTakesItOutOfItsFolder() throws {
        let store = try storeWithTwoProfiles()
        try store.replaceOpenTabs(profileID: "personal", with: treeTabs, folders: treeFolders)
        let archived = treeTabs.first { $0.id == "g0" }!
        try store.archive([archived], keepingOpen: treeTabs.filter { $0.id != "g0" }, profileID: "personal")
        XCTAssertNil(try store.archivedTabs(profileID: "personal").first?.folderID)
        XCTAssertEqual(Set(try store.folders(profileID: "personal")), Set(treeFolders))
    }

    func testDeletingAProfileDeletesItsFolders() throws {
        let store = try storeWithTwoProfiles()
        try store.replaceOpenTabs(profileID: "personal", with: treeTabs, folders: treeFolders)
        try store.replaceOpenTabs(profileID: "p-0000work", with: [], folders: [folder("W", "p-0000work")])
        try store.deleteProfile(id: "personal")
        XCTAssertEqual(try store.database.query("SELECT id FROM folders").compactMap { $0.text("id") }, ["W"])
        XCTAssertEqual(try store.database.query("SELECT COUNT(*) AS n FROM tabs").first?.integer("n"), 0)
        XCTAssertEqual(try store.database.query("PRAGMA foreign_key_check").count, 0)
    }

    func testFolderChecks() {
        let ok = BrowserStore.folderProblem(treeFolders, tabs: treeTabs, profileID: "personal")
        XCTAssertNil(ok)
        XCTAssertNotNil(BrowserStore.folderProblem([folder("F", in: "W")], tabs: [], profileID: "personal"),
                        "a parent in another profile (not among this profile's folders)")
        XCTAssertNotNil(BrowserStore.folderProblem([folder("W", "p-0000work")], tabs: [], profileID: "personal"))
        XCTAssertNotNil(BrowserStore.folderProblem([folder("A", in: "B"), folder("B", in: "A")], tabs: [], profileID: "personal"),
                        "a cycle")
        XCTAssertNotNil(BrowserStore.folderProblem([folder("F"), folder("F")], tabs: [], profileID: "personal"))
        var today = tab("t", "personal", .today, 0)
        today.folderID = "F"
        XCTAssertNotNil(BrowserStore.folderProblem([folder("F")], tabs: [today], profileID: "personal"),
                        "only pinned tabs have a folder")
        var pinned = tab("p", "personal", .pinned, 0)
        pinned.folderID = "Z"
        XCTAssertNotNil(BrowserStore.folderProblem([folder("F")], tabs: [pinned], profileID: "personal"))
    }

    func testThemeFieldsRoundTripThroughInsertAndUpdate() throws {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        _ = try store.profilesCreatingDefault()
        var work = ProfileRecord(id: "p-0000work", name: "Work", icon: "symbol:star.fill", color: "#6366ff", position: 1,
                                 appearance: .light, intensity: 0.8, grain: 0.05)
        try store.insertProfile(work)
        XCTAssertEqual(try store.profiles()[1], work)

        work.theme = ProfileTheme(appearance: .dark, intensity: 0.1, grain: 1)
        try store.updateProfile(work)
        XCTAssertEqual(try store.profiles()[1], work)
        XCTAssertEqual(try store.profiles()[0], .firstProfile)
    }

    func testAnUnknownAppearanceReadsAsDarkInsteadOfLosingTheProfile() throws {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        _ = try store.profilesCreatingDefault()
        // Not possible through the store (CHECK); a damaged value must still not hide the profile.
        try store.database.execute("PRAGMA ignore_check_constraints = ON")
        try store.database.execute("UPDATE profiles SET appearance = 'sepia' WHERE id = 'personal'")
        XCTAssertEqual(try store.profiles().map(\.appearance), [.dark])
    }
}
