import Foundation
@testable import UsunCore

/// Made-up browser data for the import tests. Nothing here is read from a real browser.
enum ImportFixtures {
    /// A new empty folder in the temporary directory. The caller removes it.
    static func makeTemporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("usun-tests-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: Arc

    /// When the fixture's one Today tab was last active (seconds since 2001).
    static let arcTodayTabLastActive: Double = 800_000_000

    /// Arc's `StorableSidebar.json`, version 1 (`sidebarSyncState`, models in `value`).
    static let arcSidebar: Data = makeArcSidebar(legacy: false)
    /// The same sidebar in the older layout: `sidebar.containers`, models not wrapped.
    static let arcSidebarLegacy: Data = makeArcSidebar(legacy: true)

    private static func makeArcSidebar(legacy: Bool) -> Data {
        /// An id followed by its model, as Arc alternates them.
        func entry(_ id: String, _ model: [String: Any]) -> [Any] {
            var model = model
            model["id"] = id
            let wrapped: [String: Any] = legacy ? model : ["value": model]
            return [id, wrapped]
        }
        func item(_ id: String, children: [String] = [], title: String? = nil, data: [String: Any]) -> [Any] {
            let name: Any = title ?? NSNull()
            return entry(id, ["childrenIds": children, "title": name, "data": data])
        }
        func tab(_ id: String, _ url: String, _ pageTitle: String, title: String? = nil, lastActive: Double? = nil) -> [Any] {
            var saved: [String: Any] = ["savedURL": url, "savedTitle": pageTitle]
            if let lastActive { saved["timeLastActiveAt"] = lastActive }
            return item(id, title: title, data: ["tab": saved])
        }
        func container(_ id: String, children: [String] = [], type: [String: Any]) -> [Any] {
            item(id, children: children, data: ["itemContainer": ["containerType": type]])
        }
        let profile1: [String: Any] = ["custom": ["_0": ["directoryBasename": "Profile 1"]]]

        let spaces: [Any] =
            entry("space-B", [
                "title": "Home",
                "profile": ["default": true],
                "customInfo": ["iconType": ["icon": "star"]],
                "containerIDs": ["pinned", "B-pinned", "unpinned", "B-unpinned"],
            ])
            + entry("space-A", [
                "title": "Work",
                "profile": profile1,
                "customInfo": [
                    "iconType": ["emoji_v2": "💼"],
                    // As Arc writes it: the colour and its modifiers under background.single.
                    "windowTheme": [
                        "background": ["single": ["_0": [
                            "contentOverBackgroundAppearance": "light",
                            "isVibrant": true,
                            "style": ["color": ["_0": ["blendedSingleColor": ["_0": [
                                "color": ["red": 0, "green": 0.76, "blue": 1, "alpha": 1, "colorSpace": "extendedSRGB"],
                                "modifiers": ["intensityFactor": 0.7, "noiseFactor": 0.2, "overlay": "grain"],
                            ]]]]],
                        ]]],
                        "primaryColorPalette": ["midTone": ["red": 1, "green": 0, "blue": 0, "alpha": 1]],
                    ],
                ],
                "containerIDs": ["unpinned", "A-unpinned", "pinned", "A-pinned"],
            ])

        var items: [Any] = []
        items += container("A-pinned", children: ["tab-mail", "folder-1", "no-such-item", "tab-settings", "folder-loop"],
                           type: ["spaceItems": ["_0": "space-A"]])
        items += tab("tab-mail", "https://mail.example.com/", "Mail")
        items += item("folder-1", children: ["tab-docs", "folder-inner", "tab-calendar"], title: "Folder",
                      data: ["list": [String: Any]()])
        items += tab("tab-docs", "https://docs.example.com/", "Docs", title: "My Docs")
        items += item("folder-inner", children: ["tab-wiki", "folder-1"], title: "Inner", data: ["list": [String: Any]()])
        items += tab("tab-wiki", "https://wiki.example.com/", "Wiki")
        items += tab("tab-calendar", "https://calendar.example.com/", "Calendar")
        items += tab("tab-settings", "chrome://settings", "Settings")
        items += item("folder-loop", children: ["folder-loop"], title: "Loop", data: ["list": [String: Any]()])
        items += container("A-unpinned", children: ["tab-news"], type: ["spaceItems": ["_0": "space-A"]])
        items += tab("tab-news", "https://news.example.com/", "News", lastActive: arcTodayTabLastActive)
        items += container("B-pinned", type: ["spaceItems": ["_0": "space-B"]])
        items += container("B-unpinned", type: ["spaceItems": ["_0": "space-B"]])
        items += container("top-apps-1", children: ["tab-favorite"], type: ["topApps": ["_0": profile1]])
        items += tab("tab-favorite", "https://usun.dev/", "Usun")

        let root: [String: Any]
        if legacy {
            root = ["version": 1, "sidebar": ["containers": [["global": [String: Any]()], ["spaces": spaces, "items": items]]]]
        } else {
            root = ["version": 1, "sidebarSyncState": [
                "container": ["value": ["orderedSpaceIDs": ["space-B", "space-A"]]],
                "spaceModels": spaces,
                "items": items,
            ]]
        }
        // The fixture is fixed: it always serializes.
        return try! JSONSerialization.data(withJSONObject: root)
    }

    // MARK: Chromium

    /// The "now" of the Chromium fixtures: their dates are set around it.
    static let now = Date(timeIntervalSince1970: 1_780_000_000)
    static let day: TimeInterval = 24 * 3600
    /// The fixture browser's Safe Storage password.
    static let safeStoragePassword = "peanuts"

    /// `date` as Chromium stores it: microseconds since 1601-01-01 UTC.
    static func chromiumMicroseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 + 11_644_473_600) * 1_000_000)
    }

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    /// A `History` database with five pages: two to import (usun.dev, visited 5 times a
    /// day ago, and a file page with no title), one hidden, one `chrome://` and one last
    /// visited 400 days ago. With `wal`, the rows stay in the `-wal` file for as long as
    /// the returned connection is kept.
    @discardableResult
    static func makeHistory(at url: URL, wal: Bool = false) throws -> Database {
        let database = try Database(path: url.path)
        if wal { try database.query("PRAGMA journal_mode = WAL") }
        try database.execute("""
            CREATE TABLE urls (
              id INTEGER PRIMARY KEY AUTOINCREMENT, url LONGVARCHAR, title LONGVARCHAR,
              visit_count INTEGER DEFAULT 0 NOT NULL, typed_count INTEGER DEFAULT 0 NOT NULL,
              last_visit_time INTEGER NOT NULL, hidden INTEGER DEFAULT 0 NOT NULL
            )
            """)
        let rows: [(url: String, title: String?, count: Int64, age: TimeInterval, hidden: Int64)] = [
            ("https://usun.dev/", "Usun", 5, day, 0),
            ("https://hidden.example/", "Hidden", 2, day, 1),
            ("chrome://settings/", "Settings", 3, day, 0),
            ("https://old.example/", "Old", 9, 400 * day, 0),
            ("file:///tmp/a.html", nil, 1, 2 * day, 0),
        ]
        for row in rows {
            try database.query(
                "INSERT INTO urls (url, title, visit_count, last_visit_time, hidden) VALUES (?, ?, ?, ?, ?)",
                [.text(row.url), row.title.map { .text($0) } ?? .null, .integer(row.count),
                 .integer(chromiumMicroseconds(now - row.age)), .integer(row.hidden)]
            )
        }
        return database
    }

    /// A `Cookies` database of the given `meta.version`, its values encrypted with `key`:
    /// 1. `plain.example` "p": a plain `value`, expires in a day;
    /// 2. `.example.com` "sid" = "secret-token": encrypted, Secure, HttpOnly, SameSite=Lax;
    /// 3. a partitioned cookie (skipped);
    /// 4. a cookie that expired yesterday (skipped);
    /// 5. `session.example` "s" = "only-now": encrypted, no expiry, SameSite=Strict;
    /// 6. `broken.example` "b": encrypted with another key (fails).
    static func makeCookies(at url: URL, version: Int, key: Data) throws {
        let database = try Database(path: url.path)
        try database.execute("""
            CREATE TABLE meta (key LONGVARCHAR NOT NULL UNIQUE PRIMARY KEY, value LONGVARCHAR);
            CREATE TABLE cookies (
              creation_utc INTEGER NOT NULL, host_key TEXT NOT NULL, top_frame_site_key TEXT NOT NULL,
              name TEXT NOT NULL, value TEXT NOT NULL, encrypted_value BLOB NOT NULL, path TEXT NOT NULL,
              expires_utc INTEGER NOT NULL, is_secure INTEGER NOT NULL, is_httponly INTEGER NOT NULL,
              has_expires INTEGER NOT NULL, samesite INTEGER NOT NULL
            );
            """)
        try database.query("INSERT INTO meta (key, value) VALUES ('version', ?)", [.text(String(version))])
        let otherKey = ChromiumCookieCrypto.key(fromSafeStoragePassword: "another password")
        func encrypted(_ value: String, host: String, key: Data = key) -> Data {
            ChromiumCookieCrypto.encrypt(value, key: key, hostKey: host, databaseVersion: version)
        }
        let tomorrow = chromiumMicroseconds(now + day)
        let rows: [(host: String, partition: String, name: String, value: String, encrypted: Data, path: String,
                    expires: Int64, secure: Int64, httpOnly: Int64, hasExpires: Int64, sameSite: Int64)] = [
            ("plain.example", "", "p", "plain-value", Data(), "/", tomorrow, 0, 0, 1, -1),
            (".example.com", "", "sid", "", encrypted("secret-token", host: ".example.com"), "/app",
             chromiumMicroseconds(now + 30 * day), 1, 1, 1, 1),
            ("partitioned.example", "https://top.example", "part", "", encrypted("x", host: "partitioned.example"), "/",
             tomorrow, 1, 0, 1, 0),
            ("expired.example", "", "e", "", encrypted("x", host: "expired.example"), "/",
             chromiumMicroseconds(now - day), 0, 0, 1, -1),
            ("session.example", "", "s", "", encrypted("only-now", host: "session.example"), "/", 0, 0, 0, 0, 2),
            ("broken.example", "", "b", "", encrypted("x", host: "broken.example", key: otherKey), "/",
             tomorrow, 0, 0, 1, -1),
        ]
        for row in rows {
            // Database binds no blobs: the encrypted value goes in as a hex literal.
            try database.query("""
                INSERT INTO cookies (creation_utc, host_key, top_frame_site_key, name, value, encrypted_value, path,
                  expires_utc, is_secure, is_httponly, has_expires, samesite)
                VALUES (0, ?, ?, ?, ?, X'\(hex(row.encrypted))', ?, ?, ?, ?, ?, ?)
                """, [.text(row.host), .text(row.partition), .text(row.name), .text(row.value), .text(row.path),
                      .integer(row.expires), .integer(row.secure), .integer(row.httpOnly), .integer(row.hasExpires),
                      .integer(row.sameSite)])
        }
    }

    /// A `Login Data` database with two saved logins (made-up, with dummy passwords).
    static func makeLoginData(at url: URL) throws {
        let database = try Database(path: url.path)
        try database.execute("""
            CREATE TABLE logins (origin_url VARCHAR NOT NULL, username_value VARCHAR, password_value BLOB);
            INSERT INTO logins VALUES ('https://a.example/', 'ann', X'763130'), ('https://b.example/', 'bob', X'763130');
            """)
    }
}
