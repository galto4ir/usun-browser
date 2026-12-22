import XCTest
@testable import UsunCore

final class ChromiumDataTests: XCTestCase {
    private var folder: URL!
    private let now = ImportFixtures.now
    private let day = ImportFixtures.day
    private let key = ChromiumCookieCrypto.key(fromSafeStoragePassword: ImportFixtures.safeStoragePassword)

    override func setUpWithError() throws {
        folder = try ImportFixtures.makeTemporaryFolder()
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func file(_ name: String) -> URL {
        folder.appendingPathComponent(name)
    }

    // MARK: Profiles

    func testProfilesFromLocalState() {
        let localState = """
        {"profile": {"info_cache": {
          "Profile 2": {"name": "Side"}, "Profile 10": {"name": "Ten"},
          "Default": {"name": "Galt"}, "Profile 1": {"gaia_name": "no name here"}
        }}}
        """
        XCTAssertEqual(ChromiumData.profiles(localState: Data(localState.utf8)), [
            .init(directory: "Default", name: "Galt"),
            .init(directory: "Profile 1", name: "Profile 1"),
            .init(directory: "Profile 2", name: "Side"),
            .init(directory: "Profile 10", name: "Ten"),
        ])
    }

    func testProfileFoldersThatAreNotPlainNamesAreSkipped() {
        let localState = """
        {"profile": {"info_cache": {
          "": {"name": "Empty"}, ".": {"name": "Dot"}, "..": {"name": "Up"}, "../Chrome": {"name": "Escape"},
          "/etc": {"name": "Root"}, "a:b": {"name": "Colon"}, "Profile 3": {"name": "Fine"}
        }}}
        """
        XCTAssertEqual(ChromiumData.profiles(localState: Data(localState.utf8)), [.init(directory: "Profile 3", name: "Fine")])
        for name in ["", ".", "..", "a/b", "/", "a:b", "../x"] {
            XCTAssertFalse(ChromiumData.isValidProfileDirectory(name), name)
        }
        for name in ["Default", "Profile 1", "..hidden", "a.b", "Профиль"] {
            XCTAssertTrue(ChromiumData.isValidProfileDirectory(name), name)
        }
    }

    func testAnEmptyOrUnreadableLocalStateMeansTheDefaultProfile() {
        let fallback = [ChromiumData.BrowserProfile(directory: "Default", name: "Default")]
        XCTAssertEqual(ChromiumData.profiles(localState: Data(#"{"profile": {"info_cache": {}}}"#.utf8)), fallback)
        XCTAssertEqual(ChromiumData.profiles(localState: Data("{}".utf8)), fallback)
        XCTAssertEqual(ChromiumData.profiles(localState: Data("garbage".utf8)), fallback)
        XCTAssertEqual(ChromiumData.profiles(localState: Data()), fallback)
    }

    // MARK: Bookmarks

    func testBookmarksFromEveryRootFlattened() {
        let json = """
        {"roots": {
          "bookmark_bar": {"type": "folder", "name": "Bookmarks bar", "children": [
            {"type": "url", "name": "Usun", "url": "https://usun.dev/", "date_added": "13390000000000000"},
            {"type": "folder", "name": "Dev", "children": [
              {"type": "url", "name": "Swift", "url": "https://swift.org/", "date_added": "13390000001000000"},
              {"type": "folder", "name": "Deeper", "children": [
                {"type": "url", "name": "Local", "url": "file:///tmp/a.html"}
              ]},
              {"type": "url", "name": "Bookmarklet", "url": "javascript:alert(1)", "date_added": "13390000000000000"}
            ]}
          ]},
          "other": {"type": "folder", "children": [
            {"type": "url", "name": "Other", "url": "http://other.example/", "date_added": "0"},
            {"type": "url", "name": "Settings", "url": "chrome://settings/"}
          ]},
          "synced": {"type": "folder", "children": [
            {"type": "url", "name": "Phone", "url": "https://phone.example/", "date_added": "not a number"}
          ]},
          "sync_transaction_version": "1"
        }, "version": 1}
        """
        let first = Date(timeIntervalSince1970: 1_745_526_400)  // 2025-04-24 20:26:40 UTC
        XCTAssertEqual(ChromiumData.bookmarks(from: Data(json.utf8)), [
            ImportedBookmark(url: "https://usun.dev/", title: "Usun", created: first),
            ImportedBookmark(url: "https://swift.org/", title: "Swift", created: first + 1),
            ImportedBookmark(url: "file:///tmp/a.html", title: "Local", created: nil),
            ImportedBookmark(url: "http://other.example/", title: "Other", created: nil),
            ImportedBookmark(url: "https://phone.example/", title: "Phone", created: nil),
        ])
        XCTAssertEqual(ChromiumData.bookmarks(from: Data("garbage".utf8)), [])
        XCTAssertEqual(ChromiumData.bookmarks(from: Data("{}".utf8)), [])
    }

    func testChromiumTime() {
        XCTAssertEqual(
            ChromiumData.date(fromChromiumMicroseconds: 13_390_000_000_000_000),
            Date(timeIntervalSince1970: 1_745_526_400)
        )
        XCTAssertEqual(ChromiumData.date(fromChromiumMicroseconds: 11_644_473_600_000_000), Date(timeIntervalSince1970: 0))
        XCTAssertEqual(
            ChromiumData.date(fromChromiumMicroseconds: 11_644_473_600_500_000), Date(timeIntervalSince1970: 0.5)
        )
    }

    // MARK: History

    func testHistoryKeepsRecentVisibleWebPages() throws {
        try ImportFixtures.makeHistory(at: file("History"))
        let visits = try ChromiumData.history(profileFolder: folder, now: now)
        XCTAssertEqual(visits, [
            ImportedVisit(url: "https://usun.dev/", title: "Usun", visitCount: 5, lastVisit: now - day),
            ImportedVisit(url: "file:///tmp/a.html", title: "", visitCount: 1, lastVisit: now - 2 * day),
        ])
        // A year later, even those are too old.
        XCTAssertEqual(try ChromiumData.history(profileFolder: folder, now: now + HistoryStore.retention), [])
    }

    func testAMissingHistoryFileIsNothingToImport() throws {
        XCTAssertEqual(try ChromiumData.history(profileFolder: folder, now: now), [])
    }

    func testACorruptHistoryFileThrows() throws {
        try Data("not a database, just some text that is long enough".utf8).write(to: file("History"))
        XCTAssertThrowsError(try ChromiumData.history(profileFolder: folder, now: now))
    }

    func testTheSourceFileIsNotModifiedAndItsWALIsRead() throws {
        // The "browser" still has the file open: its rows are only in the -wal file.
        let browser = try ImportFixtures.makeHistory(at: file("History"), wal: true)
        let wal = file("History-wal")
        XCTAssertGreaterThan(try Data(contentsOf: wal).count, 0, "the fixture's rows are in the WAL")
        let before = (try Data(contentsOf: file("History")), try Data(contentsOf: wal))

        let visits = try ChromiumData.history(profileFolder: folder, now: now)
        XCTAssertEqual(visits.map(\.url), ["https://usun.dev/", "file:///tmp/a.html"])

        XCTAssertEqual(try Data(contentsOf: file("History")), before.0)
        XCTAssertEqual(try Data(contentsOf: wal), before.1)
        XCTAssertEqual(try browser.query("SELECT count(*) AS n FROM urls").first?.integer("n"), 5)
    }

    // MARK: Cookies

    private var expectedCookies: [ImportedCookie] {
        [
            ImportedCookie(host: "plain.example", name: "p", value: "plain-value", path: "/", expires: now + day),
            ImportedCookie(
                host: ".example.com", name: "sid", value: "secret-token", path: "/app", expires: now + 30 * day,
                isSecure: true, isHTTPOnly: true, sameSite: .lax
            ),
            ImportedCookie(host: "session.example", name: "s", value: "only-now", path: "/", expires: nil, sameSite: .strict),
        ]
    }

    func testCookiesAreDecryptedAndFiltered() throws {
        try ImportFixtures.makeCookies(at: file("Cookies"), version: 24, key: key)
        let before = try Data(contentsOf: file("Cookies"))
        let result = try ChromiumData.cookies(profileFolder: folder, key: key, now: now)
        XCTAssertEqual(result.cookies, expectedCookies)
        XCTAssertEqual(result.failed, 1, "the one encrypted with another key")
        XCTAssertEqual(try Data(contentsOf: file("Cookies")), before)
    }

    func testCookiesOfAnOlderDatabaseHaveNoHostHash() throws {
        try ImportFixtures.makeCookies(at: file("Cookies"), version: 23, key: key)
        let result = try ChromiumData.cookies(profileFolder: folder, key: key, now: now)
        XCTAssertEqual(result.cookies, expectedCookies)
        XCTAssertEqual(result.failed, 1)
    }

    func testWithoutAKeyOnlyPlainCookiesAreReturned() throws {
        try ImportFixtures.makeCookies(at: file("Cookies"), version: 24, key: key)
        let result = try ChromiumData.cookies(profileFolder: folder, key: nil, now: now)
        XCTAssertEqual(result.cookies, [expectedCookies[0]])
        XCTAssertEqual(result.failed, 3, "every encrypted cookie that would have been imported")

        let wrong = ChromiumCookieCrypto.key(fromSafeStoragePassword: "wrong")
        let other = try ChromiumData.cookies(profileFolder: folder, key: wrong, now: now)
        XCTAssertEqual(other.cookies, [expectedCookies[0]])
        XCTAssertEqual(other.failed, 3)
    }

    func testCookiesAreFoundInTheNetworkFolder() throws {
        try FileManager.default.createDirectory(at: file("Network"), withIntermediateDirectories: true)
        try ImportFixtures.makeCookies(at: file("Network/Cookies"), version: 24, key: key)
        let result = try ChromiumData.cookies(profileFolder: folder, key: key, now: now)
        XCTAssertEqual(result.cookies, expectedCookies)
        XCTAssertEqual(result.failed, 1)
    }

    func testAMissingCookiesFileIsNothingToImport() throws {
        let result = try ChromiumData.cookies(profileFolder: folder, key: key, now: now)
        XCTAssertEqual(result.cookies, [])
        XCTAssertEqual(result.failed, 0)
    }

    func testACorruptCookiesFileThrows() throws {
        try Data("not a database, just some text that is long enough".utf8).write(to: file("Cookies"))
        XCTAssertThrowsError(try ChromiumData.cookies(profileFolder: folder, key: key, now: now))
    }

    // MARK: Saved passwords

    func testSavedPasswordsAreCounted() throws {
        XCTAssertEqual(ChromiumData.savedPasswordCount(profileFolder: folder), 0, "no file")
        try ImportFixtures.makeLoginData(at: file("Login Data"))
        XCTAssertEqual(ChromiumData.savedPasswordCount(profileFolder: folder), 2, "an older database without some columns")
        try Data("not a database".utf8).write(to: file("Login Data"))
        XCTAssertEqual(ChromiumData.savedPasswordCount(profileFolder: folder), 0)
    }

    func testLoginsAreDecryptedAndNeverSaveRowsLeftOut() throws {
        XCTAssertTrue(try ChromiumData.logins(profileFolder: folder, key: key).logins.isEmpty, "no file")
        let database = try Database(path: file("Login Data").path)
        try database.execute("""
            CREATE TABLE logins (origin_url VARCHAR NOT NULL, username_value VARCHAR, password_value BLOB,
              blacklisted_by_user INTEGER NOT NULL, scheme INTEGER NOT NULL, date_created INTEGER NOT NULL,
              date_last_used INTEGER NOT NULL);
            """)
        func insert(_ url: String, _ user: String, _ password: String, never: Int = 0, scheme: Int = 0,
                    used: Int64 = 0, key: Data) throws {
            let hex = password.isEmpty ? "" : ChromiumCookieCrypto.encrypt(password, key: key, hostKey: "", databaseVersion: 0)
                .map { String(format: "%02x", $0) }.joined()
            try database.query("INSERT INTO logins VALUES (?, ?, X'\(hex)', ?, ?, 13300000000000000, ?)",
                               [.text(url), .text(user), .integer(Int64(never)), .integer(Int64(scheme)), .integer(used)])
        }
        try insert("https://Shop.example/login?next=/", "ann", "pässword", used: 13_310_000_000_000_000, key: key)
        try insert("http://localhost:8080/", "", "only", key: key)
        try insert("https://never.example/", "", "", never: 1, key: key)
        try insert("https://federated.example/", "ann", "", key: key)
        try insert("https://router.example/", "admin", "basic", scheme: 1, key: key)
        try insert("android://abc@com.example.app/", "ann", "app", key: key)
        try insert("https://other.example/", "bob", "lost", key: Data(repeating: 9, count: 16))

        let result = try ChromiumData.logins(profileFolder: folder, key: key)
        XCTAssertEqual(result.logins.map(\.origin), ["https://shop.example", "http://localhost:8080"])
        XCTAssertEqual(result.logins.map(\.username), ["ann", ""])
        XCTAssertEqual(result.logins.map(\.password), ["pässword", "only"])
        XCTAssertNotNil(result.logins[0].lastUsed)
        XCTAssertNil(result.logins[1].lastUsed)
        XCTAssertEqual(result.failed, 1)
        XCTAssertEqual(ChromiumData.savedPasswordCount(profileFolder: folder), 3)
    }
}
