import Foundation
import SQLite3

public enum BrowserStoreError: Error, Equatable, CustomStringConvertible {
    /// The file was written by a newer Usun Browser (its schema is newer than this one knows).
    /// It is left untouched.
    case newerVersion(found: Int, supported: Int)
    /// No profile has this id.
    case noSuchProfile(String)
    /// A tab names a folder the profile doesn't have.
    case noSuchFolder(String)
    /// After an update of the file's structure, rows pointed at rows that don't exist and
    /// could not be removed. The update was undone and the file left as it was.
    case brokenReferences(count: Int)

    public var description: String {
        switch self {
        case .newerVersion(let found, let supported):
            return "The data was saved by a newer version of Usun Browser (schema \(found); this version reads up to \(supported))."
        case .noSuchProfile(let id):
            return "There is no profile with id \(id)."
        case .noSuchFolder(let id):
            return "There is no folder with id \(id) in this profile."
        case .brokenReferences(let count):
            return "Updating the saved data found \(count) broken references; the data was left as it was."
        }
    }
}

/// Everything Usun Browser saves in `app.sqlite`: profiles, tabs (open and archived)
/// and small settings. Use it from the main thread.
public final class BrowserStore {
    public let database: Database
    /// Each profile's history (same database).
    public let history: HistoryStore
    /// Each profile's bookmarks (same database).
    public let bookmarks: BookmarkStore
    /// Each profile's saved logins (same database, passwords sealed).
    public let passwords: PasswordStore
    /// What sites may do (notifications, camera…), per profile.
    public let permissions: SitePermissionStore
    static let schemaVersion = 8

    public init(database: Database) throws {
        self.database = database
        history = HistoryStore(database: database)
        bookmarks = BookmarkStore(database: database)
        passwords = PasswordStore(database: database)
        permissions = SitePermissionStore(database: database)
        try migrate()
    }

    /// A store for one incognito session: in memory, gone when it is let go, with the
    /// incognito stand-in as its only profile.
    public static func incognito() throws -> BrowserStore {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        try store.insertProfile(.incognito)
        return store
    }

    /// Opens the store at `url`, creating it if needed.
    ///
    /// Only a file that is positively damaged (SQLite says it is corrupt or not a database,
    /// or the integrity check finds problems) is replaced: it is moved, with its `-wal` and
    /// `-shm` files, to "<name>.<yyyyMMdd-HHmmss>.bak" (never overwriting an older backup)
    /// and a fresh store is created. `backup` is then that file's URL, so the app can tell
    /// the user. Every other error (the file is locked or unreadable, the disk is full, the
    /// schema is newer: `BrowserStoreError.newerVersion`) is thrown and the file is left alone.
    public static func open(at url: URL) throws -> (store: BrowserStore, backup: URL?) {
        try open(at: url, now: Date())
    }

    static func open(at url: URL, now: Date) throws -> (store: BrowserStore, backup: URL?) {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        do {
            return (try openChecked(url), nil)
        } catch let damage as DamagedFile {
            NSLog("Usun: %@ is damaged (%@); moving it aside", url.path, damage.reason)
        }
        let moved = try moveAside(url, now: now)
        do {
            return (try openChecked(url), moved.backup)
        } catch {
            // Put the original back rather than leave the user with neither. Remove every
            // file the failed attempt made first: a stray -wal must never be paired with it.
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(atPath: url.path + suffix)
            }
            for (original, backup) in moved.files {
                try? FileManager.default.moveItem(at: backup, to: original)
            }
            throw error
        }
    }

    /// Thrown by `openChecked` only when there is positive evidence that the file is damaged.
    private struct DamagedFile: Error, CustomStringConvertible {
        let reason: String
        var description: String { "damaged database: \(reason)" }
    }

    private static func openChecked(_ url: URL) throws -> BrowserStore {
        let database: Database
        do {
            database = try Database(path: url.path)
            guard try database.integrityCheck() else { throw DamagedFile(reason: "integrity check failed") }
        } catch let error as DatabaseError where error.isCorruption {
            throw DamagedFile(reason: "\(error)")
        }
        // A newer schema is not damage: refuse before changing anything in the file.
        let version = try database.userVersion()
        guard version <= schemaVersion else {
            throw BrowserStoreError.newerVersion(found: version, supported: schemaVersion)
        }
        let mode = try database.query("PRAGMA journal_mode = WAL").first?.text("journal_mode")
        if mode?.lowercased() != "wal" {
            // Some volumes (network shares, some external disks) refuse WAL. The default
            // rollback journal is just as safe, only slower: carry on in that mode.
            NSLog("Usun: %@ stays in journal mode %@ (WAL refused)", url.path, mode ?? "unknown")
        }
        try database.execute("PRAGMA synchronous = NORMAL")
        return try BrowserStore(database: database)
    }

    /// Moves the damaged file and its `-wal`/`-shm` files (they hold its latest commits) to
    /// a backup name that isn't taken. Returns the backup and the moves made, to undo them.
    private static func moveAside(_ url: URL, now: Date) throws -> (backup: URL, files: [(URL, URL)]) {
        let files = FileManager.default
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: now)
        let directory = url.deletingLastPathComponent()
        var backup = directory.appendingPathComponent("\(url.lastPathComponent).\(stamp).bak")
        var attempt = 1
        while ["", "-wal", "-shm"].contains(where: { files.fileExists(atPath: backup.path + $0) }) {
            attempt += 1
            backup = directory.appendingPathComponent("\(url.lastPathComponent).\(stamp)-\(attempt).bak")
        }

        var moved: [(URL, URL)] = []
        do {
            for suffix in ["", "-wal", "-shm"] {
                let from = URL(fileURLWithPath: url.path + suffix)
                let to = URL(fileURLWithPath: backup.path + suffix)
                guard suffix.isEmpty || files.fileExists(atPath: from.path) else { continue }
                try files.moveItem(at: from, to: to)
                moved.append((from, to))
            }
        } catch {
            for (from, to) in moved.reversed() { try? files.moveItem(at: to, to: from) }
            throw error
        }
        return (backup, moved)
    }

    private func migrate() throws {
        let version = try database.userVersion()
        guard version <= Self.schemaVersion else {
            throw BrowserStoreError.newerVersion(found: version, supported: Self.schemaVersion)
        }
        guard version < Self.schemaVersion else { return }
        // Tables are rebuilt (CREATE new, copy, DROP, RENAME; schema v4 rebuilds `tabs`).
        // With foreign keys on, dropping a parent table would cascade and delete its
        // children (dropping `profiles` would delete every tab), so foreign keys are off for
        // the whole migration. PRAGMA foreign_keys has no effect inside a transaction, so it
        // is set before BEGIN and checked; PRAGMA foreign_key_check runs before COMMIT (rows
        // it reports are removed, see removeOrphanRows), and foreign keys are turned back on
        // afterwards, whatever happened.
        try database.execute("PRAGMA foreign_keys = OFF")
        defer {
            do {
                try database.execute("PRAGMA foreign_keys = ON")
            } catch {
                NSLog("Usun: could not turn foreign keys back on: %@", "\(error)")
            }
        }
        guard try database.query("PRAGMA foreign_keys").first?.integer("foreign_keys") == 0 else {
            preconditionFailure("BrowserStore must be created outside a transaction")
        }
        try database.transaction {
            if version < 1 {
                try database.execute("""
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
                    """)
            }
            if version < 2 {
                // USUN brand: the first profile becomes Astral Blue, unless the user
                // already picked a color (only Plan 2A's untouched default amber changes).
                try database.query(
                    "UPDATE profiles SET color = '#00c2ff' WHERE id = 'personal' AND color = '#f5a524'"
                )
            }
            if version < 3 {
                try database.execute(Self.historyAndBookmarksSchema)
            }
            if version < 4 {
                try addProfileThemeColumns()
                try addFoldersAndFavorites()
            }
            if version < 5 {
                try addSplits()
            }
            if version < 6 {
                try addProfileGlassColumn()
            }
            if version < 7 {
                try database.execute(PasswordStore.schema)
            }
            if version < 8 {
                try database.execute(SitePermissionStore.schema)
            }
            let broken = try removeOrphanRows()
            guard broken.isEmpty else {
                NSLog("Usun: the migration found %d broken references; nothing was changed", broken.count)
                throw BrowserStoreError.brokenReferences(count: broken.count)
            }
            try database.setUserVersion(Self.schemaVersion)
        }
    }

    /// Rows that point at rows that don't exist (`PRAGMA foreign_key_check`; only possible
    /// if they were written with foreign keys off, as by an old build) would make every
    /// migration fail, and the user could never open their data again. They can never be
    /// shown (their profile or folder is gone), so they are deleted, one line logged per
    /// table with the count (never their content), and the check runs again; removing a
    /// row can leave rows that pointed at it, so it repeats while it removes something.
    /// Returns what the last check still reports (rows it can't delete): the caller throws.
    private func removeOrphanRows() throws -> [Row] {
        var broken = try database.query("PRAGMA foreign_key_check")
        for _ in 0..<8 where !broken.isEmpty {
            var removed: [String: Int] = [:]
            for row in broken {
                guard let table = row.text("table"), let rowid = row.integer("rowid") else { continue }
                let name = "\"" + table.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                try database.query("DELETE FROM \(name) WHERE rowid = ?", [.integer(rowid)])
                removed[table, default: 0] += database.changes
            }
            for (table, count) in removed.sorted(by: { $0.key < $1.key }) where count > 0 {
                NSLog("Usun: the migration removed %d rows of %@ that pointed at missing rows", count, table)
            }
            guard removed.values.contains(where: { $0 > 0 }) else { break }
            broken = try database.query("PRAGMA foreign_key_check")
        }
        return broken
    }

    /// Schema v3: history (with its full-text index, kept by triggers) and bookmarks, per
    /// profile. ON DELETE CASCADE removes them with their profile; the cascade fires the
    /// delete trigger, so the index stays in step. The index is rebuilt at the end, so rows
    /// written before it (or its triggers) existed are indexed too.
    private static let historyAndBookmarksSchema = """
        CREATE TABLE IF NOT EXISTS history (
          id INTEGER PRIMARY KEY,
          profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
          url TEXT NOT NULL,
          title TEXT NOT NULL,
          visit_count INTEGER NOT NULL,
          last_visit REAL NOT NULL,
          UNIQUE (profile_id, url)
        );
        CREATE INDEX IF NOT EXISTS history_by_recency ON history (profile_id, last_visit DESC);
        CREATE VIRTUAL TABLE IF NOT EXISTS history_fts USING fts5(
          title, url, content='history', content_rowid='id', tokenize='trigram'
        );
        CREATE TRIGGER IF NOT EXISTS history_ai AFTER INSERT ON history BEGIN
          INSERT INTO history_fts (rowid, title, url) VALUES (new.id, new.title, new.url);
        END;
        CREATE TRIGGER IF NOT EXISTS history_ad AFTER DELETE ON history BEGIN
          INSERT INTO history_fts (history_fts, rowid, title, url) VALUES ('delete', old.id, old.title, old.url);
        END;
        CREATE TRIGGER IF NOT EXISTS history_au AFTER UPDATE OF title, url ON history BEGIN
          INSERT INTO history_fts (history_fts, rowid, title, url) VALUES ('delete', old.id, old.title, old.url);
          INSERT INTO history_fts (rowid, title, url) VALUES (new.id, new.title, new.url);
        END;
        CREATE TABLE IF NOT EXISTS bookmarks (
          id TEXT PRIMARY KEY,
          profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
          url TEXT NOT NULL,
          title TEXT NOT NULL,
          created REAL NOT NULL,
          UNIQUE (profile_id, url)
        );
        INSERT INTO history_fts(history_fts) VALUES('rebuild');
        """

    /// Schema v4, part 1: each profile's theme. Existing profiles get
    /// `ProfileTheme.existingProfile` (close to the navy look they had). A column that is
    /// already there is left as it is, so the step can run again safely.
    /// Schema v6: each profile's glass (how much of the desktop shows through). Existing
    /// profiles keep the look they had. Safe to run again.
    private func addProfileGlassColumn() throws {
        guard try !columns(of: "profiles").contains("glass") else { return }
        try database.execute(
            "ALTER TABLE profiles ADD COLUMN glass REAL NOT NULL DEFAULT \(ProfileTheme.standardGlass)"
        )
    }

    private func addProfileThemeColumns() throws {
        let existing = try columns(of: "profiles")
        let added = [
            ("appearance", "TEXT NOT NULL DEFAULT 'dark' CHECK (appearance IN ('light', 'dark'))"),
            ("intensity", "REAL NOT NULL DEFAULT 0.25"),
            ("grain", "REAL NOT NULL DEFAULT 0.3"),
        ]
        for (name, definition) in added where !existing.contains(name) {
            try database.execute("ALTER TABLE profiles ADD COLUMN \(name) \(definition)")
        }
    }

    /// Schema v4, part 2: Pinned folders, and the `favorite` section with each tab's
    /// `folder_id`. `tabs` is rebuilt (its CHECK changes), keeping every row; foreign keys
    /// are off during the migration (see `migrate`). A tab's folder is set to NULL if the
    /// folder is deleted. Safe to run again.
    private func addFoldersAndFavorites() throws {
        try database.execute("""
            CREATE TABLE IF NOT EXISTS folders (
              id TEXT PRIMARY KEY,
              profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
              parent_id TEXT REFERENCES folders(id) ON DELETE CASCADE,
              title TEXT NOT NULL,
              position INTEGER NOT NULL,
              is_open INTEGER NOT NULL DEFAULT 1 CHECK (is_open IN (0, 1))
            );
            CREATE INDEX IF NOT EXISTS folders_by_profile ON folders (profile_id, parent_id, position);
            """)
        let count = { try self.database.query("SELECT COUNT(*) AS n FROM tabs").first?.integer("n") ?? -1 }
        let before = try count()
        let folderColumn = try columns(of: "tabs").contains("folder_id") ? "folder_id" : "NULL"
        try database.execute("""
            CREATE TABLE tabs_new (
              id TEXT PRIMARY KEY,
              profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
              section TEXT NOT NULL CHECK (section IN ('favorite', 'pinned', 'today', 'archived')),
              position INTEGER NOT NULL,
              url TEXT NOT NULL,
              title TEXT NOT NULL,
              custom_title TEXT,
              last_active REAL NOT NULL,
              created REAL NOT NULL,
              folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL
            );
            INSERT INTO tabs_new
              (id, profile_id, section, position, url, title, custom_title, last_active, created, folder_id)
            SELECT id, profile_id, section, position, url, title, custom_title, last_active, created, \(folderColumn)
            FROM tabs;
            DROP TABLE tabs;
            ALTER TABLE tabs_new RENAME TO tabs;
            CREATE INDEX tabs_by_profile ON tabs (profile_id, section, position);
            """)
        let after = try count()
        guard after == before else {
            throw DatabaseError(code: SQLITE_ERROR, message: "rebuilding tabs kept \(after) of \(before) rows")
        }
    }

    /// Schema v5: split views. A split is deleted with its profile; deleting a split
    /// clears its tabs' `split_id`. Tabs are indexed by `split_id`. Safe to run again.
    private func addSplits() throws {
        try database.execute("""
            CREATE TABLE IF NOT EXISTS splits (
              id TEXT PRIMARY KEY,
              profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
              layout TEXT NOT NULL,
              focused_tab_id TEXT
            );
            CREATE INDEX IF NOT EXISTS splits_by_profile ON splits (profile_id);
            """)
        if !(try columns(of: "tabs").contains("split_id")) {
            try database.execute("ALTER TABLE tabs ADD COLUMN split_id TEXT REFERENCES splits(id) ON DELETE SET NULL")
        }
        // A split's tabs are looked up by `split_id` (loading, and the ON DELETE SET NULL).
        try database.execute("CREATE INDEX IF NOT EXISTS tabs_by_split ON tabs (split_id)")
    }

    private func columns(of table: String) throws -> Set<String> {
        Set(try database.query("PRAGMA table_info(\(table))").compactMap { $0.text("name") })
    }

    // MARK: Profiles

    public func profiles() throws -> [ProfileRecord] {
        Self.decode(try database.query("SELECT * FROM profiles ORDER BY position, id"), Self.profile)
    }

    public func insertProfile(_ profile: ProfileRecord) throws {
        precondition(AppPaths.isValidProfileID(profile.id), "invalid profile id: \(profile.id)")
        try database.query(
            """
            INSERT INTO profiles (id, name, icon, color, position, appearance, intensity, grain, glass)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [.text(profile.id), .text(profile.name), .text(profile.icon), .text(profile.color),
             .integer(Int64(profile.position)), .text(profile.appearance.rawValue),
             .real(profile.intensity), .real(profile.grain), .real(profile.glass)]
        )
    }

    /// Changes a profile's name, icon, color, position or theme. Always UPDATE, never
    /// INSERT OR REPLACE: a replace deletes the row first, and ON DELETE CASCADE would
    /// delete all of the profile's tabs.
    public func updateProfile(_ profile: ProfileRecord) throws {
        try database.query(
            """
            UPDATE profiles SET name = ?, icon = ?, color = ?, position = ?,
              appearance = ?, intensity = ?, grain = ?, glass = ?
            WHERE id = ?
            """,
            [.text(profile.name), .text(profile.icon), .text(profile.color),
             .integer(Int64(profile.position)), .text(profile.appearance.rawValue),
             .real(profile.intensity), .real(profile.grain), .real(profile.glass), .text(profile.id)]
        )
        guard database.changes == 1 else { throw BrowserStoreError.noSuchProfile(profile.id) }
    }

    /// Deletes a profile with its tabs (open and archived, by ON DELETE CASCADE) and its
    /// settings, and records its id in `pendingProfileDeletions` in the same transaction:
    /// its Chromium folder is removed at the next launch, and only because of that record
    /// (`AppPaths.profileFoldersToRemove`). Throws `noSuchProfile`, changing nothing, if
    /// there is no such profile.
    public func deleteProfile(id: String) throws {
        try database.transaction {
            try database.query("DELETE FROM profiles WHERE id = ?", [.text(id)])
            guard database.changes == 1 else { throw BrowserStoreError.noSuchProfile(id) }
            try setSetting(SettingKey.selectedTab(profileID: id), to: nil)
            if try setting(SettingKey.currentProfile) == id {
                try setSetting(SettingKey.currentProfile, to: nil)
            }
            var pending = try pendingProfileDeletions()
            if !pending.contains(id) { pending.append(id) }
            try setPendingProfileDeletions(pending)
        }
    }

    /// Ids of deleted profiles whose folders haven't been removed yet, oldest first.
    /// An unreadable value counts as none (so nothing is removed).
    public func pendingProfileDeletions() throws -> [String] {
        guard let value = try setting(SettingKey.pendingProfileDeletions) else { return [] }
        guard let ids = try? JSONDecoder().decode([String].self, from: Data(value.utf8)) else {
            NSLog("Usun: ignored an unreadable %@ setting", SettingKey.pendingProfileDeletions)
            return []
        }
        return ids
    }

    /// Forgets `ids` (their folders are gone) and keeps the other pending deletions.
    public func clearPendingProfileDeletions(_ ids: Set<String>) throws {
        try database.transaction {
            try setPendingProfileDeletions(try pendingProfileDeletions().filter { !ids.contains($0) })
        }
    }

    private func setPendingProfileDeletions(_ ids: [String]) throws {
        let value = ids.isEmpty ? nil : String(decoding: try JSONEncoder().encode(ids), as: UTF8.self)
        try setSetting(SettingKey.pendingProfileDeletions, to: value)
    }

    /// The profiles, after creating the first one ("Personal") if there are none.
    public func profilesCreatingDefault() throws -> [ProfileRecord] {
        let existing = try profiles()
        if !existing.isEmpty { return existing }
        try insertProfile(.firstProfile)
        return [.firstProfile]
    }

    // MARK: Tabs

    /// The profile's favorites, Pinned and Today tabs, by section then position, then in
    /// the order they were saved (a split's tabs share a position and are saved in reading
    /// order). Pinned tabs in folders: build a `TabList` with `folders(profileID:)` for the
    /// sidebar order.
    public func openTabs(profileID: String) throws -> [TabRecord] {
        Self.decode(try database.query("""
            SELECT * FROM tabs WHERE profile_id = ? AND section != 'archived'
            ORDER BY CASE section WHEN 'favorite' THEN 0 WHEN 'pinned' THEN 1 ELSE 2 END, position, rowid
            """, [.text(profileID)]), Self.tab)
    }

    /// The hosts whose site icons the profile still needs (`FaviconCache.host`): those of
    /// its history and of its open tabs (favorites, Pinned, Today). Archived tabs don't count.
    public func siteIconHosts(profileID: String) throws -> Set<String> {
        let rows = try database.query("""
            SELECT url FROM history WHERE profile_id = ?
            UNION SELECT url FROM tabs WHERE profile_id = ? AND section != 'archived'
            """, [.text(profileID), .text(profileID)])
        return Set(rows.compactMap { $0.text("url").flatMap(FaviconCache.host(of:)) })
    }

    /// The profile's Pinned folders, parents before their children.
    public func folders(profileID: String) throws -> [FolderRecord] {
        let all = Self.decode(try database.query(
            "SELECT * FROM folders WHERE profile_id = ? ORDER BY position, id", [.text(profileID)]
        ), Self.folder)
        var ordered: [FolderRecord] = []
        func visit(_ parent: String?) {
            for folder in all where folder.parentID == parent {
                ordered.append(folder)
                visit(folder.id)
            }
        }
        visit(nil)
        return ordered
    }

    /// The profile's splits. A layout that can't be read becomes a row of the tabs that
    /// point at the split, in position then saved (reading) order (logged); `TabList`
    /// repairs the rest.
    public func splits(profileID: String) throws -> [SplitRecord] {
        let rows = try database.query("SELECT * FROM splits WHERE profile_id = ? ORDER BY rowid", [.text(profileID)])
        var splits: [SplitRecord] = []
        for row in rows {
            guard let id = row.text("id") else { continue }
            var layout = row.text("layout").flatMap(SplitLayout.init(json:))
            if layout == nil {
                NSLog("Usun: a split's layout could not be read; it was rebuilt from its tabs")
                let ids = try database.query(
                    "SELECT id FROM tabs WHERE split_id = ? AND profile_id = ? AND section != 'archived' ORDER BY position, rowid",
                    [.text(id), .text(profileID)]
                ).compactMap { $0.text("id") }
                layout = SplitLayout.row(Array(ids.prefix(SplitLayout.maxPanes)))
            }
            guard let layout else { continue }
            splits.append(SplitRecord(id: id, profileID: profileID, layout: layout, focusedTabID: row.text("focused_tab_id")))
        }
        return splits
    }

    /// The profile's archived tabs, most recently used first.
    public func archivedTabs(profileID: String) throws -> [TabRecord] {
        Self.decode(try database.query(
            "SELECT * FROM tabs WHERE profile_id = ? AND section = 'archived' ORDER BY last_active DESC",
            [.text(profileID)]
        ), Self.tab)
    }

    /// The profile's archived tabs whose title, name or URL contains every word of
    /// `query` (any case), most recently used first (the command bar).
    public func searchArchivedTabs(profileID: String, query: String, limit: Int) throws -> [TabRecord] {
        let words = SearchText.words(query)
        guard !words.isEmpty, limit > 0 else { return [] }
        let filter = SearchText.likeFilter(words, title: "(title || ' ' || COALESCE(custom_title, ''))", url: "url")
        return Self.decode(try database.query(
            "SELECT * FROM tabs WHERE profile_id = ? AND section = 'archived'\(filter.sql) ORDER BY last_active DESC, id LIMIT ?",
            [.text(profileID)] + filter.arguments + [.integer(Int64(limit))]
        ), Self.tab)
    }

    /// Takes a tab out of the archive: it is being reopened as a new tab. False if the
    /// profile has no such archived tab.
    @discardableResult
    public func removeArchivedTab(id: String, profileID: String) throws -> Bool {
        try database.query(
            "DELETE FROM tabs WHERE id = ? AND profile_id = ? AND section = 'archived'", [.text(id), .text(profileID)]
        )
        return database.changes == 1
    }

    /// Replaces the profile's favorites, Pinned and Today tabs with `tabs`; archived tabs
    /// and folders are kept. Throws, changing nothing, if a tab's id is already used by an
    /// archived tab or by another profile's tab, or a tab names a folder the profile
    /// doesn't have (`noSuchFolder`).
    public func replaceOpenTabs(profileID: String, with tabs: [TabRecord]) throws {
        Self.checkOpen(tabs, profileID: profileID)
        try database.transaction {
            let folderIDs = Set(try database.query(
                "SELECT id FROM folders WHERE profile_id = ?", [.text(profileID)]
            ).compactMap { $0.text("id") })
            if let missing = tabs.compactMap(\.folderID).first(where: { !folderIDs.contains($0) }) {
                throw BrowserStoreError.noSuchFolder(missing)
            }
            try database.query(
                "DELETE FROM tabs WHERE profile_id = ? AND section != 'archived'", [.text(profileID)]
            )
            for tab in tabs {
                try insert(tab)
            }
        }
    }

    /// Replaces the profile's open tabs and its folders, in one transaction; archived tabs
    /// are kept. `folders` must all be this profile's, with parents among them, and only
    /// pinned tabs may have a folder, one of `folders` (a precondition: see `folderProblem`).
    /// Throws, changing nothing, if a tab's id is already used by an archived tab or by
    /// another profile's tab, or a folder's id by another profile's folder. It also removes
    /// the profile's splits, so `tabs` must have no `splitID`.
    public func replaceOpenTabs(profileID: String, with tabs: [TabRecord], folders: [FolderRecord]) throws {
        try replaceOpenTabs(profileID: profileID, with: tabs, folders: folders, splits: [])
    }

    /// Replaces the profile's open tabs, its folders and its splits in one transaction;
    /// archived tabs are kept. Preconditions as `folderProblem` and `splitProblem` say.
    /// Throws, changing nothing, if an id is taken by another profile's row or an archived tab.
    public func replaceOpenTabs(profileID: String, with tabs: [TabRecord], folders: [FolderRecord],
                                splits: [SplitRecord]) throws {
        Self.checkOpen(tabs, profileID: profileID)
        if let problem = Self.folderProblem(folders, tabs: tabs, profileID: profileID)
            ?? Self.splitProblem(splits, tabs: tabs, profileID: profileID) {
            preconditionFailure(problem)
        }
        try database.transaction {
            try database.query(
                "DELETE FROM tabs WHERE profile_id = ? AND section != 'archived'", [.text(profileID)]
            )
            try database.query("DELETE FROM folders WHERE profile_id = ?", [.text(profileID)])
            try database.query("DELETE FROM splits WHERE profile_id = ?", [.text(profileID)])
            for folder in Self.parentsFirst(folders) {
                try database.query("""
                    INSERT INTO folders (id, profile_id, parent_id, title, position, is_open)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """, [
                        .text(folder.id), .text(folder.profileID), folder.parentID.map { .text($0) } ?? .null,
                        .text(folder.title), .integer(Int64(folder.position)), .integer(folder.isOpen ? 1 : 0),
                    ])
            }
            for split in splits {
                try database.query(
                    "INSERT INTO splits (id, profile_id, layout, focused_tab_id) VALUES (?, ?, ?, ?)",
                    [.text(split.id), .text(split.profileID), .text(split.layout.json),
                     split.focusedTabID.map { .text($0) } ?? .null]
                )
            }
            for tab in tabs {
                try insert(tab)
            }
        }
    }

    /// Why `splits` can't be saved with `tabs` as the profile's, or nil if they can: ids
    /// unique, every split the profile's with at least 2 of `tabs` in it, and every tab's
    /// split one of `splits`, never on a favorite.
    static func splitProblem(_ splits: [SplitRecord], tabs: [TabRecord], profileID: String) -> String? {
        let ids = Set(splits.map(\.id))
        guard ids.count == splits.count else { return "duplicate split ids" }
        var counts: [String: Int] = [:]
        for tab in tabs {
            guard let splitID = tab.splitID else { continue }
            if !ids.contains(splitID) { return "tab \(tab.id)'s split \(splitID) is not saved with it" }
            if tab.section == .favorite { return "favorite \(tab.id) is in a split" }
            counts[splitID, default: 0] += 1
        }
        for split in splits {
            if split.profileID != profileID { return "split \(split.id) belongs to profile \(split.profileID)" }
            if counts[split.id, default: 0] < 2 { return "split \(split.id) has fewer than 2 tabs" }
        }
        return nil
    }

    /// Why `folders` and `tabs` can't be saved as the profile's, or nil if they can: every
    /// folder is the profile's, ids are unique, each parent is one of `folders` (so never
    /// another profile's folder) and there is no cycle; only pinned tabs have a folder, and
    /// it is one of `folders`.
    static func folderProblem(_ folders: [FolderRecord], tabs: [TabRecord], profileID: String) -> String? {
        let ids = Set(folders.map(\.id))
        guard ids.count == folders.count else { return "duplicate folder ids" }
        for folder in folders {
            if folder.profileID != profileID { return "folder \(folder.id) belongs to profile \(folder.profileID)" }
            if let parent = folder.parentID, !ids.contains(parent) {
                return "folder \(folder.id)'s parent \(parent) is not one of this profile's folders"
            }
        }
        if parentsFirst(folders).count != folders.count { return "the folders form a cycle" }
        for tab in tabs {
            guard let folderID = tab.folderID else { continue }
            if tab.section != .pinned { return "tab \(tab.id) has a folder but is not pinned" }
            if !ids.contains(folderID) { return "tab \(tab.id)'s folder \(folderID) is not one of this profile's folders" }
        }
        return nil
    }

    /// `folders` ordered so each parent comes before its children (folders in a cycle, or
    /// under a missing parent, are left out).
    private static func parentsFirst(_ folders: [FolderRecord]) -> [FolderRecord] {
        var ordered: [FolderRecord] = []
        func visit(_ parent: String?) {
            for folder in folders where folder.parentID == parent {
                ordered.append(folder)
                visit(folder.id)
            }
        }
        visit(nil)
        return ordered
    }

    /// In one transaction: moves `tabs` to the archive and replaces the profile's Pinned and
    /// Today tabs with `open` (the tabs left in the window). Archived tabs keep their URL
    /// and title so they stay searchable. If anything fails, nothing changes.
    public func archive(_ tabs: [TabRecord], keepingOpen open: [TabRecord], profileID: String) throws {
        try archive(tabs, keepingOpen: open, folders: nil, splits: [], profileID: profileID)
    }

    /// As `archive(_:keepingOpen:profileID:)`, but also replaces the profile's folders with
    /// `folders` in the same transaction (as `replaceOpenTabs(profileID:with:folders:)`), so
    /// folders created since the last save never make it fail.
    public func archive(_ tabs: [TabRecord], keepingOpen open: [TabRecord], folders: [FolderRecord],
                        profileID: String) throws {
        try archive(tabs, keepingOpen: open, folders: .some(folders), splits: [], profileID: profileID)
    }

    /// As above, also replacing the profile's splits with `splits` (the window's, after the
    /// archived tabs left them).
    public func archive(_ tabs: [TabRecord], keepingOpen open: [TabRecord], folders: [FolderRecord],
                        splits: [SplitRecord], profileID: String) throws {
        try archive(tabs, keepingOpen: open, folders: .some(folders), splits: splits, profileID: profileID)
    }

    private func archive(_ tabs: [TabRecord], keepingOpen open: [TabRecord], folders: [FolderRecord]?,
                         splits: [SplitRecord], profileID: String) throws {
        let openIDs = Set(open.map(\.id))
        precondition(Set(tabs.map(\.id)).count == tabs.count, "duplicate tab ids")
        for tab in tabs {
            precondition(tab.profileID == profileID, "tab \(tab.id) belongs to profile \(tab.profileID)")
            precondition(!openIDs.contains(tab.id), "tab \(tab.id) can't be archived and open")
        }
        try database.transaction {
            for tab in tabs {
                var archived = tab
                archived.section = .archived
                archived.position = 0
                archived.folderID = nil
                archived.splitID = nil
                // Only this profile's row is replaced; another profile's row with the same
                // id makes the insert fail.
                try database.query(
                    "DELETE FROM tabs WHERE id = ? AND profile_id = ?", [.text(tab.id), .text(profileID)]
                )
                try insert(archived)
            }
            if let folders {
                try replaceOpenTabs(profileID: profileID, with: open, folders: folders, splits: splits)
            } else {
                try replaceOpenTabs(profileID: profileID, with: open)
            }
        }
    }

    private static func checkOpen(_ tabs: [TabRecord], profileID: String) {
        precondition(Set(tabs.map(\.id)).count == tabs.count, "duplicate tab ids")
        for tab in tabs {
            precondition(tab.profileID == profileID, "tab \(tab.id) belongs to profile \(tab.profileID)")
            precondition(tab.section != .archived, "use archive(_:keepingOpen:profileID:) for archived tabs")
            precondition(tab.folderID == nil || tab.section == .pinned, "only pinned tabs have a folder")
        }
    }

    /// A plain INSERT: a tab whose id is taken makes it throw (and the transaction roll back).
    private func insert(_ tab: TabRecord) throws {
        try database.query("""
            INSERT INTO tabs
              (id, profile_id, section, position, url, title, custom_title, last_active, created, folder_id, split_id)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [
                .text(tab.id), .text(tab.profileID), .text(tab.section.rawValue),
                .integer(Int64(tab.position)), .text(tab.url), .text(tab.title),
                tab.customTitle.map { .text($0) } ?? .null,
                .real(tab.lastActive.timeIntervalSinceReferenceDate),
                .real(tab.created.timeIntervalSinceReferenceDate),
                tab.folderID.map { .text($0) } ?? .null,
                tab.splitID.map { .text($0) } ?? .null,
            ])
    }

    // MARK: Settings

    public func setting(_ key: String) throws -> String? {
        try database.query("SELECT value FROM settings WHERE key = ?", [.text(key)]).first?.text("value")
    }

    /// Stores `value` under `key`, or deletes the key when `value` is nil.
    public func setSetting(_ key: String, to value: String?) throws {
        if let value {
            try database.query(
                "INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                [.text(key), .text(value)]
            )
        } else {
            try database.query("DELETE FROM settings WHERE key = ?", [.text(key)])
        }
    }

    // MARK: Rows

    struct UnreadableRow: Error, CustomStringConvertible {
        let description: String
    }

    /// Decodes each row; a row that can't be read is logged and skipped.
    static func decode<T>(_ rows: [Row], _ read: (Row) throws -> T) -> [T] {
        rows.compactMap { row in
            do {
                return try read(row)
            } catch {
                NSLog("Usun: skipped an unreadable row (id %@): %@", row.text("id") ?? "?", "\(error)")
                return nil
            }
        }
    }

    static func text(_ row: Row, _ column: String) throws -> String {
        guard let value = row.text(column) else { throw UnreadableRow(description: "\(column) is not text") }
        return value
    }

    static func integer(_ row: Row, _ column: String) throws -> Int {
        guard let value = row.integer(column) else { throw UnreadableRow(description: "\(column) is not an integer") }
        return Int(value)
    }

    static func date(_ row: Row, _ column: String) throws -> Date {
        guard let value = row.real(column) else { throw UnreadableRow(description: "\(column) is not a number") }
        return Date(timeIntervalSinceReferenceDate: value)
    }

    /// A theme value that can't be read takes the existing-profile default rather than
    /// hiding the profile (and with it, its tabs).
    private static func profile(_ row: Row) throws -> ProfileRecord {
        let fallback = ProfileTheme.existingProfile
        return ProfileRecord(
            id: try text(row, "id"), name: try text(row, "name"), icon: try text(row, "icon"),
            color: try text(row, "color"), position: try integer(row, "position"),
            appearance: row.text("appearance").flatMap(ThemeAppearance.init(rawValue:)) ?? fallback.appearance,
            intensity: row.real("intensity") ?? fallback.intensity,
            grain: row.real("grain") ?? fallback.grain,
            glass: row.real("glass") ?? ProfileTheme.standardGlass
        )
    }

    private static func tab(_ row: Row) throws -> TabRecord {
        let sectionName = try text(row, "section")
        guard let section = TabSection(rawValue: sectionName) else {
            throw UnreadableRow(description: "unknown section \(sectionName)")
        }
        return TabRecord(
            id: try text(row, "id"), profileID: try text(row, "profile_id"), section: section,
            position: try integer(row, "position"), folderID: row.text("folder_id"),
            url: try text(row, "url"), title: try text(row, "title"),
            customTitle: row.text("custom_title"),
            lastActive: try date(row, "last_active"), created: try date(row, "created"),
            splitID: row.text("split_id")
        )
    }

    private static func folder(_ row: Row) throws -> FolderRecord {
        FolderRecord(
            id: try text(row, "id"), profileID: try text(row, "profile_id"), parentID: row.text("parent_id"),
            title: try text(row, "title"), position: try integer(row, "position"),
            isOpen: (row.integer("is_open") ?? 1) != 0
        )
    }
}
