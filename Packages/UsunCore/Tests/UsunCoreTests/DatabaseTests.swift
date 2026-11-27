import XCTest
@testable import UsunCore

final class DatabaseTests: XCTestCase {
    private func memory() throws -> Database { try Database(path: ":memory:") }

    func testChangesCountsRowsTouchedByTheLastStatement() throws {
        let db = try Database(path: ":memory:")
        try db.execute("CREATE TABLE t (a INTEGER)")
        try db.query("INSERT INTO t VALUES (1)")
        try db.query("INSERT INTO t VALUES (2)")
        try db.query("UPDATE t SET a = a + 10")
        XCTAssertEqual(db.changes, 2)
        try db.query("UPDATE t SET a = 0 WHERE a = 999")
        XCTAssertEqual(db.changes, 0)
    }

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

    func testNestedTransactionRollsBackOnlyTheInnerPart() throws {
        struct Boom: Error {}
        let db = try memory()
        try db.execute("CREATE TABLE t (a INTEGER)")

        try db.transaction {
            try db.query("INSERT INTO t VALUES (1)")
            XCTAssertThrowsError(try db.transaction {
                try db.query("INSERT INTO t VALUES (2)")
                throw Boom()
            })
            try db.transaction { try db.query("INSERT INTO t VALUES (3)") }
        }

        XCTAssertEqual(try db.query("SELECT a FROM t ORDER BY a").map { $0.integer("a") }, [1, 3])
    }

    func testQueryRejectsASecondStatement() throws {
        let db = try memory()
        try db.execute("CREATE TABLE t (a INTEGER)")
        XCTAssertThrowsError(try db.query("INSERT INTO t VALUES (1); DELETE FROM t"))
        XCTAssertEqual(try db.query("SELECT COUNT(*) AS n FROM t")[0].integer("n"), 0, "nothing ran")
        XCTAssertNoThrow(try db.query("INSERT INTO t VALUES (1) ; \n "), "a trailing ; is fine")
    }

    func testQueryRejectsTheWrongNumberOfArguments() throws {
        let db = try memory()
        try db.execute("CREATE TABLE t (a INTEGER, b INTEGER)")
        XCTAssertThrowsError(try db.query("INSERT INTO t VALUES (?, ?)", [.integer(1)]))
        XCTAssertThrowsError(try db.query("INSERT INTO t VALUES (?, ?)", [.integer(1), .integer(2), .integer(3)]))
        XCTAssertEqual(try db.query("SELECT COUNT(*) AS n FROM t")[0].integer("n"), 0)
    }

    func testIntegrityCheckPassesOnAHealthyDatabase() throws {
        let db = try memory()
        try db.execute("CREATE TABLE t (a INTEGER)")
        XCTAssertTrue(try db.integrityCheck())
    }

    func testIntegrityCheckReportsADamagedIndex() throws {
        let file = try tempDir().appendingPathComponent("damaged.sqlite")
        try Self.writeDamagedDatabase(to: file)
        let db = try Database(path: file.path)
        XCTAssertFalse(try db.integrityCheck())
    }

    func testGarbageFileIsNotAccepted() throws {
        let file = try tempDir().appendingPathComponent("bad.sqlite")
        try Data(repeating: 0x41, count: 4096).write(to: file)

        // Opening may already fail; if it doesn't, the integrity check must report damage,
        // either by returning false or by failing with a corruption error.
        do {
            let db = try Database(path: file.path)
            let passed = try db.integrityCheck()
            XCTAssertFalse(passed)
        } catch let error as DatabaseError {
            XCTAssertTrue(error.isCorruption, "\(error)")
        }
    }

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    /// A real SQLite file whose index page (page 3) is overwritten: it opens, but
    /// `PRAGMA quick_check` reports problems.
    static func writeDamagedDatabase(to file: URL) throws {
        do {
            let db = try Database(path: file.path)
            try db.execute("""
                PRAGMA page_size = 4096;
                CREATE TABLE t (a TEXT);
                CREATE INDEX t_a ON t (a);
                """)
            for i in 0..<50 { try db.query("INSERT INTO t VALUES (?)", [.text("v\(i)")]) }
        }
        let handle = try FileHandle(forWritingTo: file)
        try handle.seek(toOffset: 2 * 4096)
        try handle.write(contentsOf: Data([0x0d] + [UInt8](repeating: 0, count: 7) + [UInt8](repeating: 0xff, count: 100)))
        try handle.close()
    }
}
