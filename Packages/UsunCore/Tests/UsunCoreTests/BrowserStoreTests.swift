import SQLite3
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

    func testFreshStoreIsAtTheCurrentSchemaVersion() throws {
        XCTAssertEqual(try makeStore().database.userVersion(), BrowserStore.schemaVersion)
    }

    private func record(_ id: String, profile: String, _ section: TabSection = .today, _ position: Int = 0) -> TabRecord {
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        return TabRecord(id: id, profileID: profile, section: section, position: position,
                         url: "https://example.com/\(id)", lastActive: date, created: date)
    }

    private func storeWithTwoProfiles() throws -> BrowserStore {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        _ = try store.profilesCreatingDefault()
        try store.insertProfile(ProfileRecord(id: "p-0000work", name: "Work", icon: "💼", color: "#6aa8ff", position: 1))
        return store
    }

    func testUpdateProfileChangesItButKeepsItsTabs() throws {
        let store = try storeWithTwoProfiles()
        try store.replaceOpenTabs(profileID: "p-0000work", with: [record("a", profile: "p-0000work")])
        try store.archive([record("old", profile: "p-0000work")], keepingOpen: [record("a", profile: "p-0000work")],
                          profileID: "p-0000work")

        try store.updateProfile(ProfileRecord(id: "p-0000work", name: "Job", icon: "🚀", color: "#ff6b6b", position: 1))

        XCTAssertEqual(try store.profiles()[1].name, "Job")
        XCTAssertEqual(try store.profiles()[1].icon, "🚀")
        XCTAssertEqual(try store.openTabs(profileID: "p-0000work").map(\.id), ["a"], "UPDATE must not cascade")
        XCTAssertEqual(try store.archivedTabs(profileID: "p-0000work").map(\.id), ["old"])
    }

    func testUpdatingAnUnknownProfileThrows() throws {
        let store = try storeWithTwoProfiles()
        XCTAssertThrowsError(try store.updateProfile(
            ProfileRecord(id: "p-nobody00", name: "X", icon: "⚡", color: "#f5a524", position: 9)
        )) { error in
            XCTAssertEqual(error as? BrowserStoreError, .noSuchProfile("p-nobody00"))
        }
    }

    func testInsertingAnExistingProfileIDThrowsAndKeepsItsTabs() throws {
        let store = try storeWithTwoProfiles()
        try store.replaceOpenTabs(profileID: "p-0000work", with: [record("a", profile: "p-0000work")])
        XCTAssertThrowsError(try store.insertProfile(
            ProfileRecord(id: "p-0000work", name: "Again", icon: "⚡", color: "#f5a524", position: 2)
        ))
        XCTAssertEqual(try store.openTabs(profileID: "p-0000work").map(\.id), ["a"])
    }

    func testDeleteProfileRemovesItsTabsAndSettingsOnly() throws {
        let store = try storeWithTwoProfiles()
        try store.replaceOpenTabs(profileID: "personal", with: [record("mine", profile: "personal")])
        try store.replaceOpenTabs(profileID: "p-0000work", with: [record("a", profile: "p-0000work")])
        try store.archive([record("old", profile: "p-0000work")], keepingOpen: [record("a", profile: "p-0000work")],
                          profileID: "p-0000work")
        try store.setSetting(SettingKey.selectedTab(profileID: "p-0000work"), to: "a")
        try store.setSetting(SettingKey.selectedTab(profileID: "personal"), to: "mine")
        try store.setSetting(SettingKey.currentProfile, to: "p-0000work")

        try store.deleteProfile(id: "p-0000work")

        XCTAssertEqual(try store.profiles().map(\.id), ["personal"])
        XCTAssertEqual(try store.openTabs(profileID: "p-0000work"), [])
        XCTAssertEqual(try store.archivedTabs(profileID: "p-0000work"), [])
        XCTAssertNil(try store.setting(SettingKey.selectedTab(profileID: "p-0000work")))
        XCTAssertNil(try store.setting(SettingKey.currentProfile))
        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["mine"])
        XCTAssertEqual(try store.setting(SettingKey.selectedTab(profileID: "personal")), "mine")
    }

    func testDeleteProfileRecordsItForFolderRemoval() throws {
        let store = try storeWithTwoProfiles()
        try store.insertProfile(ProfileRecord(id: "p-00000two", name: "Two", icon: "⚡", color: "#f5a524", position: 2))
        XCTAssertEqual(try store.pendingProfileDeletions(), [])

        try store.deleteProfile(id: "p-0000work")
        try store.deleteProfile(id: "p-00000two")

        XCTAssertEqual(try store.pendingProfileDeletions(), ["p-0000work", "p-00000two"])
    }

    func testDeletingAnUnknownProfileThrowsAndRecordsNothing() throws {
        let store = try storeWithTwoProfiles()
        XCTAssertThrowsError(try store.deleteProfile(id: "p-nobody00")) { error in
            XCTAssertEqual(error as? BrowserStoreError, .noSuchProfile("p-nobody00"))
        }
        XCTAssertEqual(try store.pendingProfileDeletions(), [])
        XCTAssertEqual(try store.profiles().count, 2)
    }

    func testAFailedDeleteRecordsNoPendingDeletion() throws {
        let store = try storeWithTwoProfiles()
        // Make the settings write fail inside deleteProfile's transaction.
        try store.database.execute("""
            CREATE TRIGGER no_tombstones BEFORE INSERT ON settings
            WHEN NEW.key = '\(SettingKey.pendingProfileDeletions)'
            BEGIN SELECT RAISE(ABORT, 'refused'); END;
            """)
        XCTAssertThrowsError(try store.deleteProfile(id: "p-0000work"))
        XCTAssertEqual(try store.profiles().map(\.id), ["personal", "p-0000work"], "the delete rolled back")
        XCTAssertEqual(try store.pendingProfileDeletions(), [])
    }

    func testClearingPendingDeletionsKeepsTheOthers() throws {
        let store = try storeWithTwoProfiles()
        try store.insertProfile(ProfileRecord(id: "p-00000two", name: "Two", icon: "⚡", color: "#f5a524", position: 2))
        try store.deleteProfile(id: "p-0000work")
        try store.deleteProfile(id: "p-00000two")

        try store.clearPendingProfileDeletions(["p-0000work", "p-notthere"])
        XCTAssertEqual(try store.pendingProfileDeletions(), ["p-00000two"])
        try store.clearPendingProfileDeletions(["p-00000two"])
        XCTAssertEqual(try store.pendingProfileDeletions(), [])
        XCTAssertNil(try store.setting(SettingKey.pendingProfileDeletions))
    }

    func testAResetStoreHasNoPendingDeletions() throws {
        // A reset database knows nothing about deleted profiles, so no folder is removed.
        let store = try makeStore()
        XCTAssertEqual(try store.pendingProfileDeletions(), [])
    }

    func testSchemaV2RecolorsTheDefaultAmberFirstProfileOnly() throws {
        let db = try Database(path: ":memory:")
        do {
            // A Plan 2A database: schema 1, the first profile still in its default amber.
            let store = try BrowserStore(database: db)
            _ = try store.profilesCreatingDefault()
            try store.updateProfile(ProfileRecord(id: "personal", name: "Personal", icon: "⚡", color: "#f5a524", position: 0))
            try store.insertProfile(ProfileRecord(id: "p-0000work", name: "Work", icon: "💼", color: "#f5a524", position: 1))
            try db.setUserVersion(1)
        }
        let migrated = try BrowserStore(database: db)
        XCTAssertEqual(try db.userVersion(), BrowserStore.schemaVersion)
        XCTAssertEqual(try migrated.profiles().map(\.color), ["#00c2ff", "#f5a524"],
                       "only the untouched first profile is recolored; other profiles keep their color")
    }

    func testSchemaV3AddsHistoryAndBookmarksToAV2StoreKeepingItsTabs() throws {
        let db = try Database(path: ":memory:")
        do {
            // A Plan 2B database: schema 2, with a tab and none of the v3 tables.
            let store = try BrowserStore(database: db)
            _ = try store.profilesCreatingDefault()
            try store.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0)])
            try db.execute("""
                DROP TRIGGER history_ai; DROP TRIGGER history_ad; DROP TRIGGER history_au;
                DROP TABLE history_fts; DROP TABLE history; DROP TABLE bookmarks;
                """)
            try db.setUserVersion(2)
        }
        let migrated = try BrowserStore(database: db)
        XCTAssertEqual(try db.userVersion(), BrowserStore.schemaVersion)
        XCTAssertEqual(try migrated.openTabs(profileID: "personal").map(\.id), ["a"])
        try migrated.history.recordVisit(profileID: "personal", url: "https://a.com/", title: "Alpha", at: t0)
        XCTAssertEqual(try migrated.history.search(profileID: "personal", query: "alpha", limit: 5).count, 1)
    }

    func testSchemaV3IndexesHistoryWrittenBeforeTheIndexExisted() throws {
        let db = try Database(path: ":memory:")
        do {
            // A history row saved while the index (and its triggers) didn't exist.
            let store = try BrowserStore(database: db)
            _ = try store.profilesCreatingDefault()
            try db.execute(
                "DROP TRIGGER history_ai; DROP TRIGGER history_ad; DROP TRIGGER history_au; DROP TABLE history_fts;"
            )
            try db.execute(
                "INSERT INTO history (profile_id, url, title, visit_count, last_visit) VALUES ('personal', 'https://a.com/', 'Alpha', 1, 0)"
            )
            try db.setUserVersion(2)
        }
        let migrated = try BrowserStore(database: db)
        XCTAssertEqual(try migrated.history.search(profileID: "personal", query: "alpha", limit: 5).map(\.url),
                       ["https://a.com/"])
        XCTAssertNoThrow(try db.execute("INSERT INTO history_fts(history_fts) VALUES('integrity-check')"))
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
        try store.archive([tab("a", .today, 0)], keepingOpen: [tab("b", .today, 0)], profileID: "personal")

        try store.replaceOpenTabs(profileID: "personal", with: [tab("b", .today, 0)])

        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["b"])
        XCTAssertEqual(try store.archivedTabs(profileID: "personal").map(\.id), ["a"])
        XCTAssertEqual(try store.archivedTabs(profileID: "personal")[0].section, .archived)
    }

    func testArchiveMovesTabsAndSavesTheRemainingOpenTabsTogether() throws {
        let store = try makeStore()
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0), tab("b", .today, 1), tab("c", .today, 2)])

        try store.archive([tab("a", .today, 0), tab("c", .today, 2)], keepingOpen: [tab("b", .today, 0)],
                          profileID: "personal")

        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["b"])
        XCTAssertEqual(Set(try store.archivedTabs(profileID: "personal").map(\.id)), ["a", "c"])
    }

    func testArchiveSavesFoldersCreatedSinceTheLastSave() throws {
        let store = try makeStore()
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0), tab("p", .pinned, 0)])
        // "work" and "sub" exist only in memory so far, and "p" moved into "sub".
        let work = FolderRecord(id: "work", profileID: "personal", title: "Work", position: 0)
        let sub = FolderRecord(id: "sub", profileID: "personal", parentID: "work", title: "Sub", position: 0, isOpen: false)
        var inSub = tab("p", .pinned, 0)
        inSub.folderID = "sub"

        XCTAssertThrowsError(try store.archive([tab("a", .today, 0)], keepingOpen: [inSub], profileID: "personal"),
                             "without the folders the store doesn't know \"sub\"")
        try store.archive([tab("a", .today, 0)], keepingOpen: [inSub], folders: [work, sub], profileID: "personal")

        XCTAssertEqual(try store.openTabs(profileID: "personal"), [inSub])
        XCTAssertEqual(try store.folders(profileID: "personal"), [work, sub])
        XCTAssertEqual(try store.archivedTabs(profileID: "personal").map(\.id), ["a"])
    }

    func testArchiveChangesNothingWhenItFails() throws {
        let store = try makeStore()
        try store.insertProfile(ProfileRecord(id: "work", name: "Work", icon: "💼", color: "#000000", position: 1))
        try store.replaceOpenTabs(profileID: "work", with: [tab("w", .today, 0, profile: "work")])
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0), tab("b", .today, 1)])

        // "w" belongs to another profile, so saving it as a personal open tab fails.
        XCTAssertThrowsError(try store.archive([tab("a", .today, 0)], keepingOpen: [tab("w", .today, 0)],
                                               profileID: "personal"))

        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["a", "b"])
        XCTAssertEqual(try store.archivedTabs(profileID: "personal"), [])
        XCTAssertEqual(try store.openTabs(profileID: "work").map(\.id), ["w"])
    }

    func testReplaceDoesNotOverwriteAnArchivedTab() throws {
        let store = try makeStore()
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0), tab("b", .today, 1)])
        try store.archive([tab("a", .today, 0)], keepingOpen: [tab("b", .today, 0)], profileID: "personal")

        XCTAssertThrowsError(try store.replaceOpenTabs(profileID: "personal", with: [tab("c", .today, 0), tab("a", .today, 1)]))

        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["b"], "open tabs unchanged")
        XCTAssertEqual(try store.archivedTabs(profileID: "personal").map(\.id), ["a"], "still archived")
    }

    func testReplaceDoesNotTakeOverAnotherProfilesTab() throws {
        let store = try makeStore()
        try store.insertProfile(ProfileRecord(id: "work", name: "Work", icon: "💼", color: "#000000", position: 1))
        try store.replaceOpenTabs(profileID: "work", with: [tab("w", .today, 0, profile: "work")])
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0)])

        XCTAssertThrowsError(try store.replaceOpenTabs(profileID: "personal", with: [tab("w", .today, 0)]))

        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["a"])
        XCTAssertEqual(try store.openTabs(profileID: "work").map(\.id), ["w"])
        XCTAssertEqual(try store.openTabs(profileID: "work")[0].profileID, "work")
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
            let (store, backup) = try BrowserStore.open(at: file)
            XCTAssertNil(backup)
            _ = try store.profilesCreatingDefault()
            try store.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0)])
        }
        let (again, backup) = try BrowserStore.open(at: file)
        XCTAssertNil(backup)
        XCTAssertEqual(try again.openTabs(profileID: "personal").map(\.id), ["a"])
    }

    func testOpenUsesWALAndNormalSync() throws {
        let file = try tempDir().appendingPathComponent("app.sqlite")
        let store = try BrowserStore.open(at: file).store
        XCTAssertEqual(try store.database.query("PRAGMA journal_mode")[0].text("journal_mode"), "wal")
        XCTAssertEqual(try store.database.query("PRAGMA synchronous")[0].integer("synchronous"), 1, "NORMAL")
    }

    func testOpenMovesAGarbageFileAsideWithATimestampAndStartsFresh() throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("app.sqlite")
        try Data(repeating: 0x41, count: 4096).write(to: file)

        let (store, backup) = try BrowserStore.open(at: file)

        let name = try XCTUnwrap(backup).lastPathComponent
        XCTAssertNotNil(name.range(of: #"^app\.sqlite\.\d{8}-\d{6}\.bak$"#, options: .regularExpression), name)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backup)), Data(repeating: 0x41, count: 4096))
        XCTAssertEqual(try store.profilesCreatingDefault(), [.firstProfile])
    }

    func testOpenRecoversAFileThatFailsTheIntegrityCheck() throws {
        let file = try tempDir().appendingPathComponent("app.sqlite")
        try DatabaseTests.writeDamagedDatabase(to: file)

        let (store, backup) = try BrowserStore.open(at: file)

        XCTAssertNotNil(backup)
        XCTAssertTrue(try store.database.integrityCheck())
    }

    func testRecoveringTwiceKeepsBothBackups() throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("app.sqlite")
        let now = Date()
        try Data(repeating: 0x41, count: 4096).write(to: file)
        let first = try XCTUnwrap(BrowserStore.open(at: file, now: now).backup)
        try Data(repeating: 0x42, count: 4096).write(to: file)
        let second = try XCTUnwrap(BrowserStore.open(at: file, now: now).backup)

        XCTAssertNotEqual(first, second)
        XCTAssertTrue(second.lastPathComponent.hasSuffix("-2.bak"), second.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: first), Data(repeating: 0x41, count: 4096))
        XCTAssertEqual(try Data(contentsOf: second), Data(repeating: 0x42, count: 4096))
    }

    /// End to end: the last commits live only in the WAL (the app crashed before a
    /// checkpoint), then the main file is damaged. The WAL must move with the backup so
    /// that, once the damage is repaired, the backup still has every commit.
    func testWALMovesWithTheBackup() throws {
        let dir = try tempDir()
        let live = dir.appendingPathComponent("live.sqlite")
        let file = dir.appendingPathComponent("app.sqlite")
        let liveStore = try BrowserStore.open(at: live).store
        _ = try liveStore.profilesCreatingDefault()
        try liveStore.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0)])
        try liveStore.database.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        // Only in the WAL from here on.
        try liveStore.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0), tab("b", .today, 1)])

        // Copy the files while `liveStore` is still open, as if the app had crashed.
        for suffix in ["", "-wal", "-shm"] {
            try FileManager.default.copyItem(atPath: live.path + suffix, toPath: file.path + suffix)
        }
        let walSize = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: file.path + "-wal")[.size] as? Int)
        XCTAssertGreaterThan(walSize, 0, "the commits are in the WAL")

        // Damage the main file's header.
        let header = try Data(contentsOf: file).prefix(100)
        let handle = try FileHandle(forWritingTo: file)
        try handle.write(contentsOf: Data(repeating: 0x41, count: 100))
        try handle.close()

        let (fresh, backupURL) = try BrowserStore.open(at: file)
        let backup = try XCTUnwrap(backupURL)

        XCTAssertEqual(try fresh.profiles(), [], "a fresh store")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path + "-wal"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path + "-shm"))

        // Repair the backup's header: with its WAL, it has every commit.
        let repair = try FileHandle(forWritingTo: backup)
        try repair.write(contentsOf: header)
        try repair.close()
        let restored = try BrowserStore(database: Database(path: backup.path))
        XCTAssertEqual(try restored.openTabs(profileID: "personal").map(\.id), ["a", "b"])
    }

    func testOpenFailsWithoutMovingALockedDatabase() throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("app.sqlite")
        do {
            let store = try BrowserStore.open(at: file).store
            _ = try store.profilesCreatingDefault()
        }
        // Another process holds the file: an exclusive lock, kept by a write.
        let other = try Database(path: file.path)
        try other.execute("PRAGMA locking_mode = EXCLUSIVE")
        try other.execute("BEGIN EXCLUSIVE; INSERT INTO settings (key, value) VALUES ('k', 'v')")

        XCTAssertThrowsError(try BrowserStore.open(at: file)) { error in
            XCTAssertEqual(((error as? DatabaseError)?.code ?? 0) & 0xff, SQLITE_BUSY, "\(error)")
        }

        try other.execute("COMMIT")
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(names.contains("app.sqlite"))
        XCTAssertFalse(names.contains { $0.hasSuffix(".bak") }, "\(names)")
        XCTAssertEqual(try other.query("SELECT COUNT(*) AS n FROM profiles")[0].integer("n"), 1, "data kept")
    }

    func testANewerSchemaIsRefusedAndNotMoved() throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("app.sqlite")
        do {
            let db = try Database(path: file.path)
            try db.setUserVersion(BrowserStore.schemaVersion + 1)
        }

        XCTAssertThrowsError(try BrowserStore.open(at: file)) { error in
            XCTAssertEqual(error as? BrowserStoreError,
                           .newerVersion(found: BrowserStore.schemaVersion + 1, supported: BrowserStore.schemaVersion))
        }

        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertFalse(names.contains { $0.hasSuffix(".bak") }, "\(names)")
        XCTAssertEqual(try Database(path: file.path).userVersion(), BrowserStore.schemaVersion + 1)
    }

    func testSearchArchivedTabsByTitleNameOrURL() throws {
        let store = try storeWithTwoProfiles()
        var named = tab("n", .today, 0)
        named.customTitle = "Quarterly plan"
        var old = tab("o", .today, 1)
        old.lastActive = t0 - 100
        try store.archive([named, old, tab("x", .today, 2)], keepingOpen: [], profileID: "personal")
        try store.archive([record("w", profile: "p-0000work")], keepingOpen: [], profileID: "p-0000work")

        XCTAssertEqual(try store.searchArchivedTabs(profileID: "personal", query: "quarterly", limit: 10).map(\.id), ["n"])
        XCTAssertEqual(try store.searchArchivedTabs(profileID: "personal", query: "example.com title", limit: 10).map(\.id),
                       ["n", "x", "o"], "most recently used first")
        XCTAssertEqual(try store.searchArchivedTabs(profileID: "personal", query: "example", limit: 1).count, 1)
        XCTAssertEqual(try store.searchArchivedTabs(profileID: "personal", query: "  ", limit: 10), [])
        XCTAssertEqual(try store.searchArchivedTabs(profileID: "p-0000work", query: "example", limit: 10).map(\.id), ["w"])
    }

    func testOpenTabsAreNotFoundAsArchived() throws {
        let store = try makeStore()
        try store.replaceOpenTabs(profileID: "personal", with: [tab("open", .today, 0)])
        XCTAssertEqual(try store.searchArchivedTabs(profileID: "personal", query: "example", limit: 10), [])
    }

    func testRemoveArchivedTab() throws {
        let store = try makeStore()
        try store.archive([tab("old", .today, 0)], keepingOpen: [tab("open", .today, 0)], profileID: "personal")
        XCTAssertFalse(try store.removeArchivedTab(id: "open", profileID: "personal"), "only archived tabs")
        XCTAssertFalse(try store.removeArchivedTab(id: "old", profileID: "p-nobody00"))
        XCTAssertTrue(try store.removeArchivedTab(id: "old", profileID: "personal"))
        XCTAssertEqual(try store.archivedTabs(profileID: "personal"), [])
        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["open"])
    }
}
