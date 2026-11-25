import XCTest
@testable import UsunCore

final class DatabaseTests: XCTestCase {
    private func memory() throws -> Database { try Database(path: ":memory:") }

    func testInsertsAndReadsEveryValueType() throws {
        let db = try memory()
        try db.execute("CREATE TABLE t (a INTEGER, b TEXT, c REAL, d TEXT)")
        try db.query("INSERT INTO t VALUES (?, ?, ?, ?)", [.integer(7), .text("héllo ⚡"), .real(1.5), .null])

        let rows = try db.query("SELECT * FROM t")

        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].integer("a"), 7)
        XCTAssertEqual(rows[0].text("b"), "héllo ⚡")
        XCTAssertEqual(rows[0].real("c"), 1.5)
        XCTAssertNil(rows[0].text("d"))
    }

    func testErrorsCarrySQLiteMessage() throws {
        let db = try memory()
        XCTAssertThrowsError(try db.query("SELECT * FROM missing")) { error in
            XCTAssertTrue("\(error)".contains("no such table"), "\(error)")
        }
    }

    func testTransactionCommits() throws {
        let db = try memory()
        try db.execute("CREATE TABLE t (a INTEGER)")
        try db.transaction { try db.query("INSERT INTO t VALUES (1)") }
        XCTAssertEqual(try db.query("SELECT COUNT(*) AS n FROM t")[0].integer("n"), 1)
    }

    func testTransactionRollsBackWhenBodyThrows() throws {
        struct Boom: Error {}
        let db = try memory()
        try db.execute("CREATE TABLE t (a INTEGER)")

        XCTAssertThrowsError(try db.transaction {
            try db.query("INSERT INTO t VALUES (1)")
            throw Boom()
        })

        XCTAssertEqual(try db.query("SELECT COUNT(*) AS n FROM t")[0].integer("n"), 0)
    }

    func testUserVersionRoundTrips() throws {
        let db = try memory()
        XCTAssertEqual(try db.userVersion(), 0)
        try db.setUserVersion(3)
        XCTAssertEqual(try db.userVersion(), 3)
    }

    func testForeignKeysAreEnforced() throws {
        let db = try memory()
        try db.execute("CREATE TABLE p (id TEXT PRIMARY KEY); CREATE TABLE c (pid TEXT REFERENCES p(id))")
        XCTAssertThrowsError(try db.query("INSERT INTO c VALUES ('nobody')"))
    }

    func testGarbageFileIsNotAccepted() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("bad.sqlite")
        try Data(repeating: 0x41, count: 4096).write(to: file)

        // Opening may already fail; if it doesn't, the integrity check must.
        if let db = try? Database(path: file.path) {
            XCTAssertFalse(db.passesIntegrityCheck())
        }
    }
}
