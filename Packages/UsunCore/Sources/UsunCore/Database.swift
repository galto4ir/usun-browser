import Foundation
import SQLite3

/// A value bound to or read from a SQL statement.
public enum SQLValue: Equatable, Sendable {
    case integer(Int64)
    case real(Double)
    case text(String)
    case null
}

public struct DatabaseError: Error, Equatable, CustomStringConvertible {
    public let code: Int32
    public let message: String

    public var description: String { "SQLite error \(code): \(message)" }

    /// True for SQLITE_CORRUPT and SQLITE_NOTADB: the file itself is damaged or is not a
    /// database. Every other error (busy, locked, I/O, full, can't open…) says nothing
    /// about the file's contents.
    public var isCorruption: Bool {
        let primary = code & 0xff
        return primary == SQLITE_CORRUPT || primary == SQLITE_NOTADB
    }
}

/// One result row, read by column name.
public struct Row: Sendable {
    let values: [String: SQLValue]

    public func text(_ column: String) -> String? {
        if case .text(let value) = values[column] { return value }
        return nil
    }

    public func integer(_ column: String) -> Int64? {
        if case .integer(let value) = values[column] { return value }
        return nil
    }

    public func real(_ column: String) -> Double? {
        switch values[column] {
        case .real(let value): return value
        case .integer(let value): return Double(value)
        default: return nil
        }
    }
}

/// A minimal wrapper over the system SQLite library (no dependencies).
/// Not thread-safe: use one Database from one thread (the main thread in the app).
public final class Database {
    private var handle: OpaquePointer?
    private var savepointCounter = 0

    /// SQLITE_TRANSIENT: SQLite copies bound strings before the call returns.
    private static var transient: sqlite3_destructor_type {
        unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    }

    /// Opens or creates the database file at `path` (":memory:" for a temporary one).
    public init(path: String) throws {
        let rc = sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        guard rc == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open \(path)"
            sqlite3_close_v2(handle)
            handle = nil
            throw DatabaseError(code: rc, message: message)
        }
        // Wait up to 2 s for another connection's lock instead of failing at once.
        sqlite3_busy_timeout(handle, 2000)
        try execute("PRAGMA foreign_keys = ON")
    }

    deinit {
        sqlite3_close_v2(handle)
    }

    /// How many rows the last INSERT, UPDATE or DELETE changed.
    public var changes: Int {
        Int(sqlite3_changes(handle))
    }

    /// Runs one or more statements that take no parameters (schema, pragmas).
    public func execute(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(handle, sql, nil, nil, &error)
        guard rc == SQLITE_OK else {
            let message = error.map { String(cString: $0) } ?? lastMessage
            sqlite3_free(error)
            throw DatabaseError(code: rc, message: message)
        }
    }

    /// Runs one statement with `?` parameters and returns its rows (none for writes).
    /// Throws if `sql` holds more than one statement or `arguments` doesn't match the `?`s.
    @discardableResult
    public func query(_ sql: String, _ arguments: [SQLValue] = []) throws -> [Row] {
        var statement: OpaquePointer?
        var rest = ""
        var rc = sql.withCString { text in
            var tail: UnsafePointer<CChar>?
            let rc = sqlite3_prepare_v2(handle, text, -1, &statement, &tail)
            if let tail { rest = String(cString: tail) }
            return rc
        }
        guard rc == SQLITE_OK else { throw DatabaseError(code: rc, message: lastMessage) }
        defer { sqlite3_finalize(statement) }
        guard rest.allSatisfy({ $0.isWhitespace || $0 == ";" }) else {
            throw DatabaseError(code: SQLITE_MISUSE, message: "query runs one statement; found more: \(rest)")
        }
        guard statement != nil else { throw DatabaseError(code: SQLITE_MISUSE, message: "no statement in: \(sql)") }
        let expected = Int(sqlite3_bind_parameter_count(statement))
        guard arguments.count == expected else {
            throw DatabaseError(
                code: SQLITE_RANGE, message: "\(arguments.count) arguments for \(expected) parameters in: \(sql)"
            )
        }

        for (index, value) in arguments.enumerated() {
            let position = Int32(index + 1)
            switch value {
            case .integer(let v): rc = sqlite3_bind_int64(statement, position, v)
            case .real(let v): rc = sqlite3_bind_double(statement, position, v)
            case .text(let v): rc = sqlite3_bind_text(statement, position, v, -1, Self.transient)
            case .null: rc = sqlite3_bind_null(statement, position)
            }
            guard rc == SQLITE_OK else { throw DatabaseError(code: rc, message: lastMessage) }
        }

        var rows: [Row] = []
        while true {
            rc = sqlite3_step(statement)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw DatabaseError(code: rc, message: lastMessage) }
            var values: [String: SQLValue] = [:]
            for column in 0..<sqlite3_column_count(statement) {
                let name = String(cString: sqlite3_column_name(statement, column))
                switch sqlite3_column_type(statement, column) {
                case SQLITE_INTEGER: values[name] = .integer(sqlite3_column_int64(statement, column))
                case SQLITE_FLOAT: values[name] = .real(sqlite3_column_double(statement, column))
                case SQLITE_TEXT: values[name] = .text(String(cString: sqlite3_column_text(statement, column)))
                default: values[name] = .null
                }
            }
            rows.append(Row(values: values))
        }
        return rows
    }

    /// Runs `body` in a transaction: either all of it is saved, or none of it if it throws.
    /// Inside another transaction it uses a savepoint, so only `body`'s changes are undone.
    public func transaction(_ body: () throws -> Void) throws {
        if sqlite3_get_autocommit(handle) == 0 {
            savepointCounter += 1
            let name = "s\(savepointCounter)"
            try execute("SAVEPOINT \(name)")
            do {
                try body()
                try execute("RELEASE \(name)")
            } catch {
                try? execute("ROLLBACK TO \(name)")
                try? execute("RELEASE \(name)")
                throw error
            }
            return
        }
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    /// `PRAGMA user_version`, used as the schema version.
    public func userVersion() throws -> Int {
        Int(try query("PRAGMA user_version").first?.integer("user_version") ?? 0)
    }

    public func setUserVersion(_ version: Int) throws {
        try execute("PRAGMA user_version = \(version)")
    }

    /// SQLite's quick integrity check: true if it reports "ok", false if it reports damage.
    /// Throws if the check can't run (the file is locked, unreadable, or not a database:
    /// see `DatabaseError.isCorruption`).
    public func integrityCheck() throws -> Bool {
        let rows = try query("PRAGMA quick_check")
        return rows.count == 1 && rows[0].text("quick_check") == "ok"
    }

    private var lastMessage: String {
        handle.map { String(cString: sqlite3_errmsg($0)) } ?? "no database"
    }
}
