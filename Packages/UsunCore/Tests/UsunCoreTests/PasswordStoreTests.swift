import XCTest
@testable import UsunCore

final class PasswordStoreTests: XCTestCase {
    private var store: BrowserStore!
    private var passwords: PasswordStore { store.passwords }
    private let site = "https://example.com"

    override func setUpWithError() throws {
        store = try BrowserStore(database: Database(path: ":memory:"))
        for id in ["a", "b"] {
            try store.insertProfile(ProfileRecord(id: id, name: id, icon: "🛠", color: "#00c2ff", position: 0))
        }
        passwords.key = { Data(repeating: 7, count: 32) }
    }

    func testOriginIsSchemeHostAndPort() {
        XCTAssertEqual(LoginOrigin.of("https://Example.com/login?a=b#c"), "https://example.com")
        XCTAssertEqual(LoginOrigin.of("https://example.com:443/"), "https://example.com")
        XCTAssertEqual(LoginOrigin.of("http://localhost:8080/x"), "http://localhost:8080")
        XCTAssertEqual(LoginOrigin.of("https://example.com@evil.test/"), "https://evil.test")
        XCTAssertEqual(LoginOrigin.of("http://[::1]:3000/"), "http://[::1]:3000")
        for url in ["", "about:blank", "file:///etc/hosts", "data:text/html,x", "chrome://version", "android://x@app/", "javascript:1"] {
            XCTAssertNil(LoginOrigin.of(url), url)
        }
        XCTAssertEqual(LoginOrigin.displayName("https://example.com"), "example.com")
        XCTAssertEqual(LoginOrigin.displayName("http://example.com"), "http://example.com")
    }

    func testSavedPasswordComesBackAndIsNotStoredInTheClear() throws {
        try passwords.save(profileID: "a", origin: site, username: "ann", password: "s3cret-ü")
        let login = try XCTUnwrap(passwords.logins(profileID: "a").first)
        XCTAssertEqual(try passwords.password(of: login.id), "s3cret-ü")
        let sealed = try XCTUnwrap(store.database.query("SELECT sealed FROM passwords").first?.text("sealed"))
        let bytes = try XCTUnwrap(Data(base64Encoded: sealed))
        XCTAssertNil(bytes.range(of: Data("s3cret".utf8)))
    }

    func testLoginsAreOnlyForTheirProfileAndExactOrigin() throws {
        try passwords.save(profileID: "a", origin: site, username: "ann", password: "x")
        XCTAssertEqual(try passwords.logins(profileID: "a", origin: site).count, 1)
        XCTAssertTrue(try passwords.logins(profileID: "b", origin: site).isEmpty)
        for other in ["http://example.com", "https://www.example.com", "https://example.com:8443", "https://example.com.evil.test"] {
            XCTAssertTrue(try passwords.logins(profileID: "a", origin: other).isEmpty, other)
        }
    }

    func testASealedPasswordMovedToAnotherSiteCannotBeRead() throws {
        try passwords.save(profileID: "a", origin: site, username: "ann", password: "x")
        try store.database.execute("UPDATE passwords SET origin = 'https://evil.test'")
        let login = try XCTUnwrap(passwords.logins(profileID: "a").first)
        XCTAssertThrowsError(try passwords.password(of: login.id)) { XCTAssertEqual($0 as? PasswordStoreError, .unreadable) }
    }

    func testOffers() throws {
        func offer(_ user: String, _ password: String) throws -> PasswordStore.Offer {
            try passwords.offer(profileID: "a", origin: site, username: user, password: password)
        }
        XCTAssertEqual(try offer("ann", "one"), .save)
        XCTAssertEqual(try offer("ann", ""), .nothing)
        try passwords.save(profileID: "a", origin: site, username: "ann", password: "one")
        XCTAssertEqual(try offer("ann", "one"), .nothing)
        XCTAssertEqual(try offer("ann", "two"), .update)
        XCTAssertEqual(try offer("bob", "one"), .save)
        try passwords.save(profileID: "a", origin: site, username: "ann", password: "two")
        XCTAssertEqual(try passwords.logins(profileID: "a").count, 1)
        XCTAssertEqual(try offer("ann", "two"), .nothing)
        try passwords.setNeverSaved(true, profileID: "a", origin: site)
        XCTAssertEqual(try offer("bob", "one"), .nothing)
        XCTAssertEqual(try passwords.neverSaved(profileID: "a"), [site])
        try passwords.setNeverSaved(false, profileID: "a", origin: site)
        XCTAssertEqual(try offer("bob", "one"), .save)
    }

    func testAnUnreadableKeyIsAnErrorAndSavesNothing() throws {
        try passwords.save(profileID: "a", origin: site, username: "ann", password: "one")
        passwords.key = { throw PasswordStoreError.keyUnavailable("denied") }
        XCTAssertThrowsError(try passwords.offer(profileID: "a", origin: site, username: "ann", password: "one"))
        XCTAssertThrowsError(try passwords.save(profileID: "a", origin: site, username: "bob", password: "x"))
        XCTAssertThrowsError(try passwords.add([ImportedLogin(origin: site, username: "c", password: "x")], profileID: "a"))
        XCTAssertEqual(try passwords.logins(profileID: "a").map(\.username), ["ann"], "listing needs no key")
    }

    func testImportKeepsWhatIsAlreadySaved() throws {
        try passwords.save(profileID: "a", origin: site, username: "ann", password: "mine")
        let added = try passwords.add([
            ImportedLogin(origin: site, username: "ann", password: "theirs"),
            ImportedLogin(origin: site, username: "bob", password: "new"),
            ImportedLogin(origin: site, username: "bob", password: "older"),
        ], profileID: "a")
        XCTAssertEqual(added, 1)
        let byName = try Dictionary(uniqueKeysWithValues: passwords.logins(profileID: "a").map { ($0.username, try passwords.password(of: $0.id)) })
        XCTAssertEqual(byName, ["ann": "mine", "bob": "new"])
    }

    func testTheLastUsedLoginComesFirst() throws {
        let early = Date(timeIntervalSinceReferenceDate: 100)
        for name in ["ann", "bob"] {
            try passwords.save(profileID: "a", origin: site, username: name, password: "x", now: early)
        }
        let bob = try XCTUnwrap(passwords.logins(profileID: "a", origin: site).first { $0.username == "bob" })
        try passwords.markUsed(bob.id)
        XCTAssertEqual(try passwords.logins(profileID: "a", origin: site).map(\.username), ["bob", "ann"])
    }

    func testDeletingAProfileDeletesItsPasswords() throws {
        try passwords.save(profileID: "a", origin: site, username: "ann", password: "x")
        try passwords.setNeverSaved(true, profileID: "a", origin: site)
        XCTAssertFalse(try passwords.isEmpty())
        try store.deleteProfile(id: "a")
        XCTAssertTrue(try passwords.isEmpty())
        XCTAssertTrue(try store.database.query("SELECT 1 FROM password_never").isEmpty)
    }

    func testAVersion6DatabaseGetsTheTables() throws {
        let database = try Database(path: ":memory:")
        _ = try BrowserStore(database: database)
        try database.execute("DROP TABLE passwords; DROP TABLE password_never")
        try database.setUserVersion(6)
        XCTAssertTrue(try BrowserStore(database: database).passwords.isEmpty())
        XCTAssertEqual(try database.userVersion(), BrowserStore.schemaVersion)
    }
}
