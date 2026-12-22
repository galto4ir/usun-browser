import Foundation

/// Reads a Chromium browser's data (Arc, Chrome, Brave, Edge): the profile list, and a
/// profile folder's bookmarks, history, cookies and saved logins. Databases are
/// never opened in place: each is copied to a temporary folder, read there, and the copy
/// is deleted.
public enum ChromiumData {
    public struct BrowserProfile: Equatable, Sendable {
        /// The profile's folder in the browser's data folder ("Default", "Profile 1"…).
        public var directory: String
        /// The name the user sees in the browser.
        public var name: String

        public init(directory: String, name: String) {
            self.directory = directory
            self.name = name
        }
    }

    // MARK: Local State and Bookmarks (JSON)

    /// Whether `name` can be a profile folder inside the browser's data folder: not
    /// empty, not "." or "..", and without "/" or ":" (it must not lead anywhere else).
    public static func isValidProfileDirectory(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains(":")
    }

    /// The browser's profiles from its `Local State` file (`profile.info_cache`), sorted
    /// by folder with `Default` first. If it lists none, the single profile `Default`.
    /// A folder name that isn't valid (`isValidProfileDirectory`) is skipped.
    public static func profiles(localState: Data) -> [BrowserProfile] {
        let root = (try? JSONSerialization.jsonObject(with: localState)) as? [String: Any]
        let cache = (root?["profile"] as? [String: Any])?["info_cache"] as? [String: Any] ?? [:]
        guard !cache.isEmpty else { return [BrowserProfile(directory: "Default", name: "Default")] }
        let profiles = cache.filter { isValidProfileDirectory($0.key) }.map { directory, info in
            let name = (info as? [String: Any])?["name"] as? String
            return BrowserProfile(directory: directory, name: name.flatMap { $0.isEmpty ? nil : $0 } ?? directory)
        }
        return profiles.sorted { first, second in
            if (first.directory == "Default") != (second.directory == "Default") { return first.directory == "Default" }
            // Numeric, so that "Profile 2" comes before "Profile 10".
            return first.directory.compare(second.directory, options: .numeric) == .orderedAscending
        }
    }

    /// The bookmarks of a `Bookmarks` file: the bookmarks bar, then "other", then synced
    /// ones, each walked depth-first with folders flattened. Only http, https and file.
    public static func bookmarks(from data: Data) -> [ImportedBookmark] {
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard let roots = root?["roots"] as? [String: Any] else { return [] }
        var bookmarks: [ImportedBookmark] = []
        func walk(_ value: Any?) {
            guard let node = value as? [String: Any] else { return }
            if node["type"] as? String == "url" {
                guard let url = node["url"] as? String, HistoryStore.isRecorded(url) else { return }
                let added = (node["date_added"] as? String).flatMap { Int64($0) } ?? 0
                bookmarks.append(ImportedBookmark(
                    url: url, title: node["name"] as? String ?? "",
                    created: added > 0 ? date(fromChromiumMicroseconds: added) : nil
                ))
            } else {
                for child in node["children"] as? [Any] ?? [] { walk(child) }
            }
        }
        for name in ["bookmark_bar", "other", "synced"] { walk(roots[name]) }
        return bookmarks
    }

    /// Chromium's time: microseconds since 1601-01-01 UTC.
    public static func date(fromChromiumMicroseconds value: Int64) -> Date {
        let (seconds, microseconds) = value.quotientAndRemainder(dividingBy: 1_000_000)
        return Date(timeIntervalSince1970: Double(seconds - 11_644_473_600) + Double(microseconds) / 1_000_000)
    }

    // MARK: History, Cookies and Login Data (SQLite, read from a copy)

    /// The profile's visible http, https and file pages visited within
    /// `HistoryStore.retention` of `now`, as its `History` file lists them.
    ///
    /// Reads from `profileFolder` after copying the files it needs to a temporary folder
    /// (never opens the browser's own files). No `History` file is nothing to import
    /// (empty); throws if it can't be read.
    public static func history(profileFolder: URL, now: Date) throws -> [ImportedVisit] {
        let file = profileFolder.appendingPathComponent("History")
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try ImportFiles.withCopy(of: file) { copy in
            let database = try Database(path: copy.path)
            let rows = try database.query(
                "SELECT url, title, visit_count, last_visit_time FROM urls WHERE hidden = 0 ORDER BY id"
            )
            let oldest = now.addingTimeInterval(-HistoryStore.retention)
            return rows.compactMap { row in
                guard let url = row.text("url"), HistoryStore.isRecorded(url),
                      let time = row.integer("last_visit_time")
                else { return nil }
                let lastVisit = date(fromChromiumMicroseconds: time)
                guard lastVisit >= oldest else { return nil }
                return ImportedVisit(
                    url: url, title: row.text("title") ?? "", visitCount: Int(row.integer("visit_count") ?? 1),
                    lastVisit: lastVisit
                )
            }
        }
    }

    /// The profile's cookies from its `Cookies` file (in `Network/`, or in the profile
    /// folder itself as older versions had it), read from a copy. Partitioned and expired
    /// cookies are skipped. Encrypted values are decrypted with `key`
    /// (`ChromiumCookieCrypto.key`): one that can't be, or any of them when `key` is nil,
    /// is left out and counted in `failed`. The values are secrets: keep them in memory.
    /// No `Cookies` file is nothing to import (empty); throws if it can't be read.
    public static func cookies(profileFolder: URL, key: Data?, now: Date) throws -> (cookies: [ImportedCookie], failed: Int) {
        let inNetwork = profileFolder.appendingPathComponent("Network/Cookies")
        let file = FileManager.default.fileExists(atPath: inNetwork.path)
            ? inNetwork : profileFolder.appendingPathComponent("Cookies")
        guard FileManager.default.fileExists(atPath: file.path) else { return ([], 0) }
        return try ImportFiles.withCopy(of: file) { copy in
            let database = try Database(path: copy.path)
            let meta = try database.query("SELECT value FROM meta WHERE key = 'version'").first
            let version = meta?.integer("value").map(Int.init) ?? meta?.text("value").flatMap { Int($0) } ?? 0
            // Older databases lack these two columns.
            let columns = Set(try database.query("PRAGMA table_info(cookies)").compactMap { $0.text("name") })
            let partition = columns.contains("top_frame_site_key") ? "top_frame_site_key" : "''"
            let hasExpires = columns.contains("has_expires") ? "has_expires" : "(expires_utc != 0)"
            // Database reads no blobs: the encrypted value comes back as hex text.
            let rows = try database.query("""
                SELECT host_key, name, value, hex(encrypted_value) AS encrypted_hex, path, expires_utc, is_secure,
                  is_httponly, samesite, \(hasExpires) AS has_expires, \(partition) AS top_frame_site_key
                FROM cookies ORDER BY rowid
                """)

            var cookies: [ImportedCookie] = []
            var failed = 0
            for row in rows {
                guard let host = row.text("host_key"), let name = row.text("name") else { continue }
                if let partitionKey = row.text("top_frame_site_key"), !partitionKey.isEmpty { continue }
                var expires: Date?
                if row.integer("has_expires") ?? 0 != 0, let time = row.integer("expires_utc"), time != 0 {
                    let date = date(fromChromiumMicroseconds: time)
                    guard date > now else { continue }
                    expires = date
                }
                var value = row.text("value") ?? ""
                let encrypted = data(fromHex: row.text("encrypted_hex") ?? "")
                if value.isEmpty, !encrypted.isEmpty {
                    guard let key,
                          let decrypted = ChromiumCookieCrypto.decrypt(
                              encrypted, key: key, hostKey: host, databaseVersion: version
                          )
                    else {
                        failed += 1
                        continue
                    }
                    value = decrypted
                }
                cookies.append(ImportedCookie(
                    host: host, name: name, value: value, path: row.text("path") ?? "/", expires: expires,
                    isSecure: row.integer("is_secure") ?? 0 != 0, isHTTPOnly: row.integer("is_httponly") ?? 0 != 0,
                    sameSite: ImportedSameSite(rawValue: Int(row.integer("samesite") ?? -1)) ?? .unspecified
                ))
            }
            return (cookies, failed)
        }
    }

    /// How many passwords the profile has saved for websites (`Login Data`), without
    /// decrypting any. Sites marked "never save" have rows too: they don't count. 0 if the
    /// file is missing or unreadable.
    public static func savedPasswordCount(profileFolder: URL) -> Int {
        (try? loginRows(profileFolder: profileFolder).count) ?? 0
    }

    /// The website logins saved in the profile's `Login Data`, read from a copy and
    /// decrypted with `key` (`ChromiumCookieCrypto.key`: passwords are encrypted like
    /// cookies, without the host hash). One that can't be decrypted is left out and
    /// counted in `failed`. The passwords are secrets: keep them in memory. No file is
    /// nothing to import (empty); throws if it can't be read.
    public static func logins(profileFolder: URL, key: Data) throws -> (logins: [ImportedLogin], failed: Int) {
        var logins: [ImportedLogin] = []
        var failed = 0
        for row in try loginRows(profileFolder: profileFolder) {
            guard let origin = row.text("origin_url").flatMap(LoginOrigin.of) else { continue }
            guard let password = ChromiumCookieCrypto.decrypt(
                data(fromHex: row.text("password_hex") ?? ""), key: key, hostKey: "", databaseVersion: 0
            ), !password.isEmpty else {
                failed += 1
                continue
            }
            func time(_ column: String) -> Date? {
                row.integer(column).flatMap { $0 > 0 ? date(fromChromiumMicroseconds: $0) : nil }
            }
            logins.append(ImportedLogin(
                origin: origin, username: row.text("username_value") ?? "", password: password,
                created: time("date_created"), lastUsed: time("date_last_used")
            ))
        }
        return (logins, failed)
    }

    /// The rows of `logins` that hold a password for a web page's form: not "never save"
    /// entries, sign-ins through another site, HTTP authentication or Android apps. The last
    /// used come first, so of two for the same site and username the newer one is kept.
    private static func loginRows(profileFolder: URL) throws -> [Row] {
        let file = profileFolder.appendingPathComponent("Login Data")
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try ImportFiles.withCopy(of: file) { copy in
            let database = try Database(path: copy.path)
            let columns = Set(try database.query("PRAGMA table_info(logins)").compactMap { $0.text("name") })
            func column(_ name: String) -> String { columns.contains(name) ? name : "0" }
            return try database.query("""
                SELECT origin_url, username_value, hex(password_value) AS password_hex,
                  \(column("date_created")) AS date_created, \(column("date_last_used")) AS date_last_used
                FROM logins
                WHERE \(column("blacklisted_by_user")) = 0 AND \(column("scheme")) = 0 AND length(password_value) > 0
                ORDER BY 5 DESC, rowid
                """).filter { $0.text("origin_url").flatMap(LoginOrigin.of) != nil }
        }
    }

    private static func data(fromHex hex: String) -> Data {
        var data = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while let next = hex.index(index, offsetBy: 2, limitedBy: hex.endIndex), let byte = UInt8(hex[index..<next], radix: 16) {
            data.append(byte)
            index = next
        }
        return data
    }
}
