import Foundation

/// Reads a Chromium browser's data (Arc, Chrome, Brave, Edge): the profile list, and a
/// profile folder's bookmarks, history, cookies and saved-password count. Databases are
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

    /// The browser's profiles from its `Local State` file (`profile.info_cache`), sorted
    /// by folder with `Default` first. If it lists none, the single profile `Default`.
    public static func profiles(localState: Data) -> [BrowserProfile] {
        let root = (try? JSONSerialization.jsonObject(with: localState)) as? [String: Any]
        let cache = (root?["profile"] as? [String: Any])?["info_cache"] as? [String: Any] ?? [:]
        let profiles = cache.map { directory, info in
            let name = (info as? [String: Any])?["name"] as? String
            return BrowserProfile(directory: directory, name: name.flatMap { $0.isEmpty ? nil : $0 } ?? directory)
        }
        guard !profiles.isEmpty else { return [BrowserProfile(directory: "Default", name: "Default")] }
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
    /// (never opens the browser's own files). Throws if there is no such file or it can't
    /// be read.
    public static func history(profileFolder: URL, now: Date) throws -> [ImportedVisit] {
        try withCopy(of: profileFolder.appendingPathComponent("History")) { copy in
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
    public static func cookies(profileFolder: URL, key: Data?, now: Date) throws -> (cookies: [ImportedCookie], failed: Int) {
        let inNetwork = profileFolder.appendingPathComponent("Network/Cookies")
        let file = FileManager.default.fileExists(atPath: inNetwork.path)
            ? inNetwork : profileFolder.appendingPathComponent("Cookies")
        return try withCopy(of: file) { copy in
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

    /// How many passwords the profile has saved (`Login Data`), for the import summary
    /// only: the passwords themselves are never read. 0 if the file is missing or unreadable.
    public static func savedPasswordCount(profileFolder: URL) -> Int {
        let count = try? withCopy(of: profileFolder.appendingPathComponent("Login Data")) { copy in
            let database = try Database(path: copy.path)
            return Int(try database.query("SELECT count(*) AS n FROM logins").first?.integer("n") ?? 0)
        }
        return count ?? 0
    }

    /// Runs `body` on a copy of `file` in a new private temporary folder, with the
    /// `-wal`, `-shm` and `-journal` files next to it (they hold SQLite's latest
    /// commits). The folder is deleted afterwards, whether `body` throws or not.
    static func withCopy<T>(of file: URL, _ body: (URL) throws -> T) throws -> T {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("usun-import-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: folder) }
        let copy = folder.appendingPathComponent(file.lastPathComponent)
        try files.copyItem(at: file, to: copy)
        for suffix in ["-wal", "-shm", "-journal"] where files.fileExists(atPath: file.path + suffix) {
            try files.copyItem(atPath: file.path + suffix, toPath: copy.path + suffix)
        }
        return try body(copy)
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
