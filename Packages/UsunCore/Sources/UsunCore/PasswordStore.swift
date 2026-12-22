import CryptoKit
import Foundation

/// The site a login belongs to: scheme, host and port, as in "https://example.com" or
/// "http://localhost:8080". A password is only ever offered to exactly this origin.
public enum LoginOrigin {
    /// The origin of an http or https address; nil for every other page (files, about:blank,
    /// data: and chrome: pages have no saved logins).
    public static func of(_ url: String) -> String? {
        guard let components = URLComponents(string: url), let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              var host = components.percentEncodedHost?.lowercased(), !host.isEmpty
        else { return nil }
        if host.contains(":"), !host.hasPrefix("[") { host = "[\(host)]" }
        guard let port = components.port, port != (scheme == "https" ? 443 : 80) else { return "\(scheme)://\(host)" }
        return "\(scheme)://\(host):\(port)"
    }

    /// How a site is shown: its host (with the port if it has one), with "http://" kept, as
    /// a warning that it isn't encrypted.
    public static func displayName(_ origin: String) -> String {
        origin.hasPrefix("https://") ? String(origin.dropFirst("https://".count)) : origin
    }
}

/// A saved login without its password (`PasswordStore.password(of:)` unseals that).
public struct LoginRecord: Equatable, Sendable, Identifiable {
    public var id: String
    public var profileID: String
    public var origin: String
    /// "" when the site only asked for a password.
    public var username: String
    public var created: Date
    public var lastUsed: Date?

    public var site: String { LoginOrigin.displayName(origin) }
}

public enum PasswordStoreError: Error, Equatable, CustomStringConvertible {
    /// The key that seals the passwords can't be read (the Keychain said no).
    case keyUnavailable(String)
    /// Passwords are saved, but the Keychain no longer has their key.
    case keyMissing
    /// A saved password can't be unsealed with the key.
    case unreadable
    case noSuchLogin

    public var description: String {
        switch self {
        case .keyUnavailable(let reason): return "The passwords' key could not be read from the Keychain (\(reason))."
        case .keyMissing: return "The key of your saved passwords is no longer in the Keychain, so they can't be read."
        case .unreadable: return "This password can't be read with the key in the Keychain."
        case .noSuchLogin: return "This login is no longer saved."
        }
    }
}

/// Each profile's saved logins in `app.sqlite`. Passwords are sealed (AES-256-GCM) with a
/// key the app keeps in the macOS Keychain; each one is bound to its profile, site and
/// username, so a sealed password copied to another row can't be opened. Sites and
/// usernames are not sealed. Never log a password. Use it from the main thread.
public final class PasswordStore {
    private let database: Database
    /// The 32-byte sealing key. The app sets it (Keychain); it is asked for only when a
    /// password is sealed or unsealed, never to list logins.
    public var key: () throws -> Data = { throw PasswordStoreError.keyUnavailable("not set up") }

    init(database: Database) {
        self.database = database
    }

    // MARK: Reading

    /// The profile's logins by site, then username.
    public func logins(profileID: String) throws -> [LoginRecord] {
        BrowserStore.decode(
            try database.query("SELECT * FROM passwords WHERE profile_id = ?", [.text(profileID)]), Self.login
        ).sorted { ($0.site, $0.username, $0.id) < ($1.site, $1.username, $1.id) }
    }

    /// The profile's logins for exactly this origin, the last used first.
    public func logins(profileID: String, origin: String) throws -> [LoginRecord] {
        BrowserStore.decode(try database.query("""
            SELECT * FROM passwords WHERE profile_id = ? AND origin = ?
            ORDER BY coalesce(last_used, 0) DESC, created DESC, id
            """, [.text(profileID), .text(origin)]), Self.login)
    }

    /// Whether no profile has a saved password. While one does, its key must never be replaced.
    public func isEmpty() throws -> Bool {
        try database.query("SELECT 1 FROM passwords LIMIT 1").isEmpty
    }

    public func password(of id: String) throws -> String {
        guard let row = try database.query("SELECT * FROM passwords WHERE id = ?", [.text(id)]).first
        else { throw PasswordStoreError.noSuchLogin }
        let login = try Self.login(row)
        guard let sealed = row.text("sealed").flatMap({ Data(base64Encoded: $0) }) else { throw PasswordStoreError.unreadable }
        let symmetric = try symmetricKey()
        guard let box = try? AES.GCM.SealedBox(combined: sealed),
              let plain = try? AES.GCM.open(
                  box, using: symmetric,
                  authenticating: Self.binding(login.profileID, login.origin, login.username)
              ),
              let password = String(data: plain, encoding: .utf8)
        else { throw PasswordStoreError.unreadable }
        return password
    }

    // MARK: Saving

    /// What to ask after a login on a page.
    public enum Offer: Equatable, Sendable {
        case save, update
        /// Already saved as it is, or the user said never for this site.
        case nothing
    }

    public func offer(profileID: String, origin: String, username: String, password: String) throws -> Offer {
        guard !password.isEmpty, try !isNeverSaved(profileID: profileID, origin: origin) else { return .nothing }
        guard let saved = try logins(profileID: profileID, origin: origin).first(where: { $0.username == username })
        else { return .save }
        // One that can't be unsealed is worth replacing; a key that can't be read is an error.
        do {
            return try self.password(of: saved.id) == password ? .nothing : .update
        } catch PasswordStoreError.unreadable {
            return .update
        }
    }

    /// Saves a login, or the new password of one already saved for this site and username.
    public func save(profileID: String, origin: String, username: String, password: String, now: Date = Date()) throws {
        let sealed = try seal(password, profileID: profileID, origin: origin, username: username)
        try database.query("""
            INSERT INTO passwords (id, profile_id, origin, username, sealed, created, last_used) VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(profile_id, origin, username) DO UPDATE SET sealed = excluded.sealed, last_used = excluded.last_used
            """, [.text(UUID().uuidString.lowercased()), .text(profileID), .text(origin), .text(username), .text(sealed),
                  .real(now.timeIntervalSinceReferenceDate), .real(now.timeIntervalSinceReferenceDate)])
    }

    /// Adds logins read from another browser, all or none. One already saved for the same
    /// site and username stays as it is. Returns how many were added.
    @discardableResult
    public func add(_ imported: [ImportedLogin], profileID: String, now: Date = Date()) throws -> Int {
        guard !imported.isEmpty else { return 0 }
        var added = 0
        try database.transaction {
            for login in imported {
                let sealed = try seal(login.password, profileID: profileID, origin: login.origin, username: login.username)
                try database.query("""
                    INSERT INTO passwords (id, profile_id, origin, username, sealed, created, last_used)
                    VALUES (?, ?, ?, ?, ?, ?, ?) ON CONFLICT(profile_id, origin, username) DO NOTHING
                    """, [.text(UUID().uuidString.lowercased()), .text(profileID), .text(login.origin),
                          .text(login.username), .text(sealed),
                          .real((login.created ?? now).timeIntervalSinceReferenceDate),
                          login.lastUsed.map { .real($0.timeIntervalSinceReferenceDate) } ?? .null])
                added += database.changes
            }
        }
        return added
    }

    /// The login was filled in: it is offered first next time.
    public func markUsed(_ id: String, now: Date = Date()) throws {
        try database.query("UPDATE passwords SET last_used = ? WHERE id = ?",
                           [.real(now.timeIntervalSinceReferenceDate), .text(id)])
    }

    public func remove(_ id: String) throws {
        try database.query("DELETE FROM passwords WHERE id = ?", [.text(id)])
    }

    // MARK: Sites never to ask about

    public func neverSaved(profileID: String) throws -> [String] {
        try database.query("SELECT origin FROM password_never WHERE profile_id = ? ORDER BY origin", [.text(profileID)])
            .compactMap { $0.text("origin") }
    }

    public func isNeverSaved(profileID: String, origin: String) throws -> Bool {
        try !database.query("SELECT 1 FROM password_never WHERE profile_id = ? AND origin = ?",
                            [.text(profileID), .text(origin)]).isEmpty
    }

    public func setNeverSaved(_ never: Bool, profileID: String, origin: String) throws {
        try database.query(
            never ? "INSERT OR IGNORE INTO password_never (profile_id, origin) VALUES (?, ?)"
                : "DELETE FROM password_never WHERE profile_id = ? AND origin = ?",
            [.text(profileID), .text(origin)]
        )
    }

    // MARK: Sealing

    private func symmetricKey() throws -> SymmetricKey {
        let data = try key()
        guard data.count == 32 else { throw PasswordStoreError.keyUnavailable("wrong length") }
        return SymmetricKey(data: data)
    }

    private func seal(_ password: String, profileID: String, origin: String, username: String) throws -> String {
        let box = try AES.GCM.seal(
            Data(password.utf8), using: symmetricKey(), authenticating: Self.binding(profileID, origin, username)
        )
        guard let combined = box.combined else { throw PasswordStoreError.unreadable }
        return combined.base64EncodedString()
    }

    /// What a sealed password is bound to. Encoded as JSON, so no two different triples
    /// give the same bytes.
    private static func binding(_ profileID: String, _ origin: String, _ username: String) throws -> Data {
        try JSONEncoder().encode([profileID, origin, username])
    }

    private static func login(_ row: Row) throws -> LoginRecord {
        LoginRecord(
            id: try BrowserStore.text(row, "id"), profileID: try BrowserStore.text(row, "profile_id"),
            origin: try BrowserStore.text(row, "origin"), username: try BrowserStore.text(row, "username"),
            created: try BrowserStore.date(row, "created"),
            lastUsed: row.real("last_used").map(Date.init(timeIntervalSinceReferenceDate:))
        )
    }

    /// Schema v7. ON DELETE CASCADE removes them with their profile.
    static let schema = """
        CREATE TABLE IF NOT EXISTS passwords (
          id TEXT PRIMARY KEY,
          profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
          origin TEXT NOT NULL,
          username TEXT NOT NULL,
          sealed TEXT NOT NULL,
          created REAL NOT NULL,
          last_used REAL,
          UNIQUE (profile_id, origin, username)
        );
        CREATE TABLE IF NOT EXISTS password_never (
          profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
          origin TEXT NOT NULL,
          PRIMARY KEY (profile_id, origin)
        );
        """
}
