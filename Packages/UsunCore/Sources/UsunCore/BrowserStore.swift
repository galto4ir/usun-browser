import Foundation
import SQLite3

/// Everything Usun Browser saves in `app.sqlite`: profiles, tabs (open and archived)
/// and small settings. Use it from the main thread.
public final class BrowserStore {
    public let database: Database
    static let schemaVersion = 1

    public init(database: Database) throws {
        self.database = database
        try migrate()
    }

    /// Opens the store at `url`, creating it if needed. If the file can't be read or is
    /// damaged, it is moved to "<name>.bak" (replacing an older backup) and a fresh store
    /// is created; `recovered` is then true so the app can tell the user.
    public static func open(at url: URL) throws -> (store: BrowserStore, recovered: Bool) {
        let files = FileManager.default
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let store = try? openChecked(url) {
            return (store, false)
        }
        let backup = url.appendingPathExtension("bak")
        try? files.removeItem(at: backup)
        try files.moveItem(at: url, to: backup)
        for suffix in ["-wal", "-shm"] {
            try? files.removeItem(atPath: url.path + suffix)
        }
        return (try openChecked(url), true)
    }

    private static func openChecked(_ url: URL) throws -> BrowserStore {
        let database = try Database(path: url.path)
        guard database.passesIntegrityCheck() else {
            throw DatabaseError(code: SQLITE_CORRUPT, message: "integrity check failed")
        }
        try database.execute("PRAGMA journal_mode = WAL")
        return try BrowserStore(database: database)
    }

    private func migrate() throws {
        let version = try database.userVersion()
        guard version < Self.schemaVersion else { return }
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
            try database.setUserVersion(Self.schemaVersion)
        }
    }

    // MARK: Profiles

    public func profiles() throws -> [ProfileRecord] {
        try database.query("SELECT * FROM profiles ORDER BY position, id").compactMap(Self.profile)
    }

    public func insertProfile(_ profile: ProfileRecord) throws {
        precondition(AppPaths.isValidProfileID(profile.id), "invalid profile id: \(profile.id)")
        try database.query(
            "INSERT INTO profiles (id, name, icon, color, position) VALUES (?, ?, ?, ?, ?)",
            [.text(profile.id), .text(profile.name), .text(profile.icon), .text(profile.color),
             .integer(Int64(profile.position))]
        )
    }

    /// The profiles, after creating the first one ("Personal") if there are none.
    public func profilesCreatingDefault() throws -> [ProfileRecord] {
        let existing = try profiles()
        if !existing.isEmpty { return existing }
        try insertProfile(.firstProfile)
        return [.firstProfile]
    }

    // MARK: Tabs

    /// The profile's Pinned and Today tabs, in sidebar order.
    public func openTabs(profileID: String) throws -> [TabRecord] {
        try database.query("""
            SELECT * FROM tabs WHERE profile_id = ? AND section != 'archived'
            ORDER BY CASE section WHEN 'pinned' THEN 0 ELSE 1 END, position
            """, [.text(profileID)]).compactMap(Self.tab)
    }

    /// The profile's archived tabs, most recently used first.
    public func archivedTabs(profileID: String) throws -> [TabRecord] {
        try database.query(
            "SELECT * FROM tabs WHERE profile_id = ? AND section = 'archived' ORDER BY last_active DESC",
            [.text(profileID)]
        ).compactMap(Self.tab)
    }

    /// Replaces the profile's Pinned and Today tabs with `tabs`; archived tabs are kept.
    public func replaceOpenTabs(profileID: String, with tabs: [TabRecord]) throws {
        try database.transaction {
            try database.query(
                "DELETE FROM tabs WHERE profile_id = ? AND section != 'archived'", [.text(profileID)]
            )
            for tab in tabs {
                precondition(tab.section != .archived, "use archive(_:) for archived tabs")
                try insert(tab)
            }
        }
    }

    /// Moves a tab to the archive. Its URL and title are kept so it stays searchable.
    public func archive(_ tab: TabRecord) throws {
        var archived = tab
        archived.section = .archived
        archived.position = 0
        try database.transaction {
            try database.query("DELETE FROM tabs WHERE id = ?", [.text(tab.id)])
            try insert(archived)
        }
    }

    private func insert(_ tab: TabRecord) throws {
        try database.query("""
            INSERT OR REPLACE INTO tabs
              (id, profile_id, section, position, url, title, custom_title, last_active, created)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [
                .text(tab.id), .text(tab.profileID), .text(tab.section.rawValue),
                .integer(Int64(tab.position)), .text(tab.url), .text(tab.title),
                tab.customTitle.map { .text($0) } ?? .null,
                .real(tab.lastActive.timeIntervalSinceReferenceDate),
                .real(tab.created.timeIntervalSinceReferenceDate),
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

    private static func profile(_ row: Row) -> ProfileRecord? {
        guard let id = row.text("id"), let name = row.text("name"), let icon = row.text("icon"),
              let color = row.text("color"), let position = row.integer("position")
        else { return nil }
        return ProfileRecord(id: id, name: name, icon: icon, color: color, position: Int(position))
    }

    private static func tab(_ row: Row) -> TabRecord? {
        guard let id = row.text("id"), let profileID = row.text("profile_id"),
              let section = row.text("section").flatMap(TabSection.init(rawValue:)),
              let position = row.integer("position"), let url = row.text("url"),
              let title = row.text("title"), let lastActive = row.real("last_active"),
              let created = row.real("created")
        else { return nil }
        return TabRecord(
            id: id, profileID: profileID, section: section, position: Int(position), url: url,
            title: title, customTitle: row.text("custom_title"),
            lastActive: Date(timeIntervalSinceReferenceDate: lastActive),
            created: Date(timeIntervalSinceReferenceDate: created)
        )
    }
}
