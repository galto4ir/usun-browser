# Usun Browser — Plan 2A: Sidebar Tabs Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn the one-tab window into a real tabbed browser:
- **Sidebar sections:** Pinned and Today tabs in the sidebar.
- **Tab handling:** reorder by dragging; rename, pin, close (including a "Leave site?" prompt), and reopen tabs.
- **New tabs from pages:** `target=_blank` links, ⌘-click and middle-click.
- **Per-tab status:** favicons, and a panel when a page crashes.
- **Keyboard:** the full set of tab shortcuts.
- **Persistence:** tabs are saved in SQLite and restored lazily at launch, and idle Today tabs are archived after 12 hours.

**Architecture:**
- **UsunCore (pure Swift):**
  - a small SQLite wrapper (system `libsqlite3`, no dependencies);
  - `BrowserStore`, which owns the schema (profiles, tabs, settings);
  - value types for the tab rules: `TabList` (sidebar order), `ClosedTabStack` (⌘⇧T) and `TabArchiver` (12-hour rule). All of these are unit-tested.
- **Engine bridge:** gains:
  - graceful close (`CloseBrowser(false)`, which runs onbeforeunload);
  - page focus;
  - zoom (Chromium's preset steps);
  - popup, ⌘-click and middle-click → new-tab requests;
  - crash notifications;
  - favicon downloads.
- **App:**
  - a `WindowState` per window owns the tabs and the selection, and saves 1 s after a change;
  - `TabViewModel` creates its Chromium browser only when first shown;
  - the window swaps the selected tab's view into its content area;
  - a new end-to-end smoke scenario proves that tabs survive a relaunch.

**Tech Stack:** Swift 5 mode (app) / Swift 6 (UsunCore), SwiftUI + AppKit, Objective-C++, CEF 158.0.3, SQLite3 (system), XCTest.

**Spec:** `docs/superpowers/specs/2026-11-24-usun-browser-design.md` §4, §6.1–6.2, §6.6, §8 and §9.
**Builds on:** Plan 1 (`docs/superpowers/plans/2026-11-24-usun-browser-01-foundation.md`), which is merged to `main`.

---

## Where this fits

Plan 2 in the Plan 1 series table is split into two plans:
- **2A Tabs (this plan):** one profile, many tabs.
- **2B Profiles (next plan):** several isolated profiles, the switcher and swipe, the editor, and an isolation test.

Plan 2B also covers these follow-ups: the `p-` prefix for new profile ids, `@MainActor` / `NS_SWIFT_UI_ACTOR`, and the sidebar hover-reveal.

This plan covers these follow-ups recorded in Plan 1:
- ⌘W asks the page before closing (onbeforeunload).
- Popups and ⌘-click open new tabs.
- A renderer-crash panel.
- Menu validation.
- The address field resyncs on blur/Esc and hands focus to the page.
- Window cascade.
- Smoke-test robustness: the wait is derived from the timeout, helpers are killed on a hang, and one script runs every scenario.

## Decisions (read before starting)

- **Data folder of the first profile:** the first profile's id is `personal`, so the folder `Profiles/personal` (with the logins from Plan 1) keeps working. New profiles (Plan 2B) will use `p-<random>` ids.
- **Lazy restore:** restored tabs get no Chromium browser until they are first selected. Tabs opened in the background (⌘-click) load at once, off screen: a background tab's view is simply not in the window, and its page sees `document.visibilityState == "hidden"`. (`CefBrowserHost::WasHidden` is for off-screen rendering only, so windowed browsers don't use it.)
- **Closing a tab (⌘W, ×, middle-click):** this calls `requestClose` → `CloseBrowser(false)`. The page may show "Leave site?". The tab leaves the sidebar only when `tabDidClose:` arrives. A loaded background tab is selected first (as in Chrome), so the dialog appears over the visible tab; once it has closed, the previously selected tab comes back. The next tab is selected on the next run-loop turn, never from inside CEF's close callback.
- **New tabs from pages** (`target=_blank`, `window.open` after a click, ⌘-click, middle-click) open next to the tab that asked; from a pinned tab, at the top of Today (`TabList.add(_:after:)`). A tab may ask for at most one new tab per 500 ms, so one click never opens several. Nothing opens once the window is shutting down.
- **Saved tabs that can't be read:** the main window opens without a store, so nothing overwrites the session, and the app says so ("Your saved tabs could not be read; they are left untouched").
- **Closing the window or quitting:** the session is saved first (`WindowState.shutDown()`), then the browsers are force-closed. There is no beforeunload prompt here; it would need a per-window close protocol, which is out of scope.
- **Windows:**
  - The **main window** (the one with a store) saves and restores its tabs.
  - **Extra windows** (⌘N while the main window is open) start with one new tab and are not saved, like Usun Terminal's extra windows.
  - ⌘N while the main window is closed reopens the main window with its saved tabs.
- **Empty window:** closing the last tab leaves the window open with an empty panel ("No tabs open", plus a New Tab button), like Usun Terminal's empty profile.
- **Archive:** at launch and every 10 minutes, Today tabs not shown for 12 hours are force-closed and moved to the `archived` section of the database. Plan 3's command bar searches them. The 12-hour interval is a constant for now; the setting comes with Settings.
- **Dates** are stored as `timeIntervalSinceReferenceDate` (REAL), so they round-trip exactly.
- **Corrupt database:** only when SQLite reports the file as corrupt or not a database (`SQLITE_CORRUPT`/`SQLITE_NOTADB`), or `PRAGMA quick_check` finds damage, is `app.sqlite` moved (with its `-wal` and `-shm`) to `app.sqlite.<yyyyMMdd-HHmmss>.bak` (never overwriting an older backup) and a fresh one created; the app then shows a warning naming the backup (spec §9). Any other error (locked by another process, I/O, disk full) and a schema from a newer version leave the file untouched and show a fatal alert instead.
- **Deferred to later plans:**
  - Find in page (⌘F): Plan 3, with the command bar UI.
  - Sidebar hover-reveal while hidden: Plan 2B.
  - The beforeunload prompt on window close: Plan 6.

## File map

```
Packages/UsunCore/Sources/UsunCore/
  Database.swift          NEW  SQLite wrapper (SQLValue, Row, DatabaseError, Database)
  Models.swift            NEW  ProfileRecord, TabSection, TabRecord, SettingKey
  BrowserStore.swift      NEW  schema + migrations, profiles/tabs/settings, corrupt-file recovery
  TabList.swift           NEW  sidebar order and tab rules (add/move/remove/shortcuts/neighbors)
  ClosedTabStack.swift    NEW  ⌘⇧T history
  TabArchiver.swift       NEW  12-hour archive rule
  SmokeConfig.swift       MOD  + Scenario (page / session-write / session-check)
Packages/UsunCore/Tests/UsunCoreTests/
  DatabaseTests.swift, BrowserStoreTests.swift, TabListTests.swift,
  ClosedTabStackTests.swift, TabArchiverTests.swift   NEW
  SmokeConfigTests.swift  MOD
App/Sources/Engine/
  UBTab.h, UBTab+Internal.h, UBTab.mm                 MOD  requestClose, focus, zoom,
                                                           favicon, crash, popup → delegate
  UBTabClient.h, UBTabClient.mm                       MOD  request handler, favicon URLs, popups,
                                                           ⌘-click / middle-click
  UBStrings.h             NEW  ToNSString(CefString), shared by the engine files
App/Sources/
  TabViewModel.swift      REWRITE  lazy browser, record, favicon/crash state
  WindowState.swift       NEW      tabs + selection + save + archive for one window
  Panels.swift            NEW      EmptyTabsPanel, CrashedTabPanel, UsunButtonStyle
  SidebarView.swift       REWRITE  nav, address field, Pinned/Today rows, drag & drop, rename
  BrowserWindowController.swift REWRITE  swaps tab views, panels, sidebar toggle, menu actions
  MainMenu.swift          REWRITE  File/Edit/View/Tab/Window menus with all shortcuts
  AppDelegate.swift       REWRITE  store, main/extra windows, save on quit
  SmokeRunner.swift       REWRITE  page / session-write / session-check scenarios
tests/Fixtures/tab-two.html  NEW
scripts/smoke.sh          REWRITE  all scenarios in one run (page, popup, session)
Makefile                  MOD      smoke target
README.md                 MOD      keyboard shortcuts
```

Branch: create `feat/tabs` from `main` before Task 1.

---

### Task 1: SQLite wrapper (`Database`)

**Files:**
- Create: `Packages/UsunCore/Sources/UsunCore/Database.swift`
- Test: `Packages/UsunCore/Tests/UsunCoreTests/DatabaseTests.swift`

- [ ] **Step 1: Create the branch**

Run: `cd /Users/galt/galt-tools/browser && git switch -c feat/tabs`
Expected: `Switched to a new branch 'feat/tabs'`

- [ ] **Step 2: Write the failing tests** in `DatabaseTests.swift`

```swift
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
```

- [ ] **Step 3: Run the tests to verify they fail**

Run: `cd Packages/UsunCore && swift test --filter DatabaseTests`
Expected: compile error `cannot find 'Database' in scope`.

- [ ] **Step 4: Implement `Database.swift`**

```swift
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
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `swift test --filter DatabaseTests`
Expected: `Executed 12 tests, with 0 failures`

- [ ] **Step 6: Commit**

```bash
cd /Users/galt/galt-tools/browser
git add Packages/UsunCore
git commit -m "feat(core): minimal SQLite wrapper on the system library"
```

---

### Task 2: Models and `BrowserStore`

**Files:**
- Create: `Packages/UsunCore/Sources/UsunCore/Models.swift`, `Packages/UsunCore/Sources/UsunCore/BrowserStore.swift`
- Test: `Packages/UsunCore/Tests/UsunCoreTests/BrowserStoreTests.swift`

- [ ] **Step 1: Create `Models.swift`** (plain value types; `BrowserStoreTests` exercises them)

```swift
import Foundation

/// A browsing profile: its own isolated Chromium data folder `Profiles/<id>/`.
public struct ProfileRecord: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// One emoji, as in Usun Terminal.
    public var icon: String
    /// "#rrggbb".
    public var color: String
    public var position: Int

    public init(id: String, name: String, icon: String, color: String, position: Int) {
        self.id = id
        self.name = name
        self.icon = icon
        self.color = color
        self.position = position
    }

    /// Created on first launch. Its id is "personal" so Plan 1's data folder
    /// (`Profiles/personal`, with the user's logins) keeps working.
    public static let firstProfile = ProfileRecord(
        id: "personal", name: "Personal", icon: "⚡", color: "#f5a524", position: 0
    )
}

/// Where a tab lives: the two sidebar sections, or the archive (closed after 12 idle hours).
public enum TabSection: String, Sendable, CaseIterable {
    case pinned
    case today
    case archived
}

public struct TabRecord: Equatable, Sendable, Identifiable {
    public var id: String
    public var profileID: String
    public var section: TabSection
    /// Order within its section, 0-based.
    public var position: Int
    public var url: String
    /// The page's own title (kept so restored tabs show it before they load).
    public var title: String
    /// A name the user gave the tab (double-click to rename), or nil.
    public var customTitle: String?
    /// When the tab was last shown; Today tabs are archived 12 hours after this.
    public var lastActive: Date
    public var created: Date

    public init(
        id: String = TabRecord.newID(),
        profileID: String,
        section: TabSection = .today,
        position: Int = 0,
        url: String,
        title: String = "",
        customTitle: String? = nil,
        lastActive: Date,
        created: Date
    ) {
        self.id = id
        self.profileID = profileID
        self.section = section
        self.position = position
        self.url = url
        self.title = title
        self.customTitle = customTitle
        self.lastActive = lastActive
        self.created = created
    }

    public static func newID() -> String {
        UUID().uuidString.lowercased()
    }

    /// What the sidebar shows: the user's name, else the page title, else the URL.
    public var displayTitle: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        if !title.isEmpty { return title }
        if url.isEmpty || url == "about:blank" { return "New Tab" }
        return url
    }
}

/// Keys of the `settings` table.
public enum SettingKey {
    public static func selectedTab(profileID: String) -> String {
        "selectedTab.\(profileID)"
    }
}
```

- [ ] **Step 2: Write the failing tests** in `BrowserStoreTests.swift`

```swift
import SQLite3
import XCTest
@testable import UsunCore

final class BrowserStoreTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000.25)

    private func makeStore() throws -> BrowserStore {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        _ = try store.profilesCreatingDefault()
        return store
    }

    private func tab(_ id: String, _ section: TabSection, _ position: Int, profile: String = "personal") -> TabRecord {
        TabRecord(id: id, profileID: profile, section: section, position: position,
                  url: "https://example.com/\(id)", title: "Title \(id)", lastActive: t0, created: t0)
    }

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testFreshStoreIsAtSchemaVersion1() throws {
        XCTAssertEqual(try makeStore().database.userVersion(), 1)
    }

    func testDefaultProfileIsCreatedOnlyOnce() throws {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        XCTAssertEqual(try store.profilesCreatingDefault(), [.firstProfile])
        XCTAssertEqual(try store.profilesCreatingDefault(), [.firstProfile])
        XCTAssertEqual(try store.profiles().count, 1)
        XCTAssertEqual(ProfileRecord.firstProfile.id, "personal", "keeps Plan 1's data folder")
    }

    func testOpenTabsComeBackInSidebarOrderWithAllFields() throws {
        let store = try makeStore()
        var renamed = tab("a", .today, 0)
        renamed.customTitle = "My name"
        let tabs = [tab("b", .today, 1), tab("p", .pinned, 0), renamed]

        try store.replaceOpenTabs(profileID: "personal", with: tabs)
        let loaded = try store.openTabs(profileID: "personal")

        XCTAssertEqual(loaded.map(\.id), ["p", "a", "b"])
        XCTAssertEqual(loaded[1], renamed, "every field, including dates, round-trips")
        XCTAssertNil(loaded[0].customTitle)
    }

    func testReplaceKeepsArchivedTabs() throws {
        let store = try makeStore()
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0), tab("b", .today, 1)])
        try store.archive([tab("a", .today, 0)], keepingOpen: [tab("b", .today, 0)], profileID: "personal")

        try store.replaceOpenTabs(profileID: "personal", with: [tab("b", .today, 0)])

        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["b"])
        XCTAssertEqual(try store.archivedTabs(profileID: "personal").map(\.id), ["a"])
        XCTAssertEqual(try store.archivedTabs(profileID: "personal")[0].section, .archived)
    }

    func testArchiveMovesTabsAndSavesTheRemainingOpenTabsTogether() throws {
        let store = try makeStore()
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0), tab("b", .today, 1), tab("c", .today, 2)])

        try store.archive([tab("a", .today, 0), tab("c", .today, 2)], keepingOpen: [tab("b", .today, 0)],
                          profileID: "personal")

        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["b"])
        XCTAssertEqual(Set(try store.archivedTabs(profileID: "personal").map(\.id)), ["a", "c"])
    }

    func testArchiveChangesNothingWhenItFails() throws {
        let store = try makeStore()
        try store.insertProfile(ProfileRecord(id: "work", name: "Work", icon: "💼", color: "#000000", position: 1))
        try store.replaceOpenTabs(profileID: "work", with: [tab("w", .today, 0, profile: "work")])
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0), tab("b", .today, 1)])

        // "w" belongs to another profile, so saving it as a personal open tab fails.
        XCTAssertThrowsError(try store.archive([tab("a", .today, 0)], keepingOpen: [tab("w", .today, 0)],
                                               profileID: "personal"))

        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["a", "b"])
        XCTAssertEqual(try store.archivedTabs(profileID: "personal"), [])
        XCTAssertEqual(try store.openTabs(profileID: "work").map(\.id), ["w"])
    }

    func testReplaceDoesNotOverwriteAnArchivedTab() throws {
        let store = try makeStore()
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0), tab("b", .today, 1)])
        try store.archive([tab("a", .today, 0)], keepingOpen: [tab("b", .today, 0)], profileID: "personal")

        XCTAssertThrowsError(try store.replaceOpenTabs(profileID: "personal", with: [tab("c", .today, 0), tab("a", .today, 1)]))

        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["b"], "open tabs unchanged")
        XCTAssertEqual(try store.archivedTabs(profileID: "personal").map(\.id), ["a"], "still archived")
    }

    func testReplaceDoesNotTakeOverAnotherProfilesTab() throws {
        let store = try makeStore()
        try store.insertProfile(ProfileRecord(id: "work", name: "Work", icon: "💼", color: "#000000", position: 1))
        try store.replaceOpenTabs(profileID: "work", with: [tab("w", .today, 0, profile: "work")])
        try store.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0)])

        XCTAssertThrowsError(try store.replaceOpenTabs(profileID: "personal", with: [tab("w", .today, 0)]))

        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["a"])
        XCTAssertEqual(try store.openTabs(profileID: "work").map(\.id), ["w"])
        XCTAssertEqual(try store.openTabs(profileID: "work")[0].profileID, "work")
    }

    func testSettingsCanBeSetReadAndDeleted() throws {
        let store = try makeStore()
        XCTAssertNil(try store.setting("k"))
        try store.setSetting("k", to: "v1")
        try store.setSetting("k", to: "v2")
        XCTAssertEqual(try store.setting("k"), "v2")
        try store.setSetting("k", to: nil)
        XCTAssertNil(try store.setting("k"))
    }

    func testTabsNeedAnExistingProfile() throws {
        let store = try makeStore()
        XCTAssertThrowsError(try store.replaceOpenTabs(profileID: "nobody", with: [tab("x", .today, 0, profile: "nobody")]))
    }

    func testOpenReusesAnExistingFile() throws {
        let file = try tempDir().appendingPathComponent("app.sqlite")
        do {
            let (store, backup) = try BrowserStore.open(at: file)
            XCTAssertNil(backup)
            _ = try store.profilesCreatingDefault()
            try store.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0)])
        }
        let (again, backup) = try BrowserStore.open(at: file)
        XCTAssertNil(backup)
        XCTAssertEqual(try again.openTabs(profileID: "personal").map(\.id), ["a"])
    }

    func testOpenUsesWALAndNormalSync() throws {
        let file = try tempDir().appendingPathComponent("app.sqlite")
        let store = try BrowserStore.open(at: file).store
        XCTAssertEqual(try store.database.query("PRAGMA journal_mode")[0].text("journal_mode"), "wal")
        XCTAssertEqual(try store.database.query("PRAGMA synchronous")[0].integer("synchronous"), 1, "NORMAL")
    }

    func testOpenMovesAGarbageFileAsideWithATimestampAndStartsFresh() throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("app.sqlite")
        try Data(repeating: 0x41, count: 4096).write(to: file)

        let (store, backup) = try BrowserStore.open(at: file)

        let name = try XCTUnwrap(backup).lastPathComponent
        XCTAssertNotNil(name.range(of: #"^app\.sqlite\.\d{8}-\d{6}\.bak$"#, options: .regularExpression), name)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backup)), Data(repeating: 0x41, count: 4096))
        XCTAssertEqual(try store.profilesCreatingDefault(), [.firstProfile])
    }

    func testOpenRecoversAFileThatFailsTheIntegrityCheck() throws {
        let file = try tempDir().appendingPathComponent("app.sqlite")
        try DatabaseTests.writeDamagedDatabase(to: file)

        let (store, backup) = try BrowserStore.open(at: file)

        XCTAssertNotNil(backup)
        XCTAssertTrue(try store.database.integrityCheck())
    }

    func testRecoveringTwiceKeepsBothBackups() throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("app.sqlite")
        let now = Date()
        try Data(repeating: 0x41, count: 4096).write(to: file)
        let first = try XCTUnwrap(BrowserStore.open(at: file, now: now).backup)
        try Data(repeating: 0x42, count: 4096).write(to: file)
        let second = try XCTUnwrap(BrowserStore.open(at: file, now: now).backup)

        XCTAssertNotEqual(first, second)
        XCTAssertTrue(second.lastPathComponent.hasSuffix("-2.bak"), second.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: first), Data(repeating: 0x41, count: 4096))
        XCTAssertEqual(try Data(contentsOf: second), Data(repeating: 0x42, count: 4096))
    }

    /// End to end: the last commits live only in the WAL (the app crashed before a
    /// checkpoint), then the main file is damaged. The WAL must move with the backup so
    /// that, once the damage is repaired, the backup still has every commit.
    func testWALMovesWithTheBackup() throws {
        let dir = try tempDir()
        let live = dir.appendingPathComponent("live.sqlite")
        let file = dir.appendingPathComponent("app.sqlite")
        let liveStore = try BrowserStore.open(at: live).store
        _ = try liveStore.profilesCreatingDefault()
        try liveStore.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0)])
        try liveStore.database.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        // Only in the WAL from here on.
        try liveStore.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0), tab("b", .today, 1)])

        // Copy the files while `liveStore` is still open, as if the app had crashed.
        for suffix in ["", "-wal", "-shm"] {
            try FileManager.default.copyItem(atPath: live.path + suffix, toPath: file.path + suffix)
        }
        let walSize = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: file.path + "-wal")[.size] as? Int)
        XCTAssertGreaterThan(walSize, 0, "the commits are in the WAL")

        // Damage the main file's header.
        let header = try Data(contentsOf: file).prefix(100)
        let handle = try FileHandle(forWritingTo: file)
        try handle.write(contentsOf: Data(repeating: 0x41, count: 100))
        try handle.close()

        let (fresh, backupURL) = try BrowserStore.open(at: file)
        let backup = try XCTUnwrap(backupURL)

        XCTAssertEqual(try fresh.profiles(), [], "a fresh store")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path + "-wal"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path + "-shm"))

        // Repair the backup's header: with its WAL, it has every commit.
        let repair = try FileHandle(forWritingTo: backup)
        try repair.write(contentsOf: header)
        try repair.close()
        let restored = try BrowserStore(database: Database(path: backup.path))
        XCTAssertEqual(try restored.openTabs(profileID: "personal").map(\.id), ["a", "b"])
    }

    func testOpenFailsWithoutMovingALockedDatabase() throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("app.sqlite")
        do {
            let store = try BrowserStore.open(at: file).store
            _ = try store.profilesCreatingDefault()
        }
        // Another process holds the file: an exclusive lock, kept by a write.
        let other = try Database(path: file.path)
        try other.execute("PRAGMA locking_mode = EXCLUSIVE")
        try other.execute("BEGIN EXCLUSIVE; INSERT INTO settings (key, value) VALUES ('k', 'v')")

        XCTAssertThrowsError(try BrowserStore.open(at: file)) { error in
            XCTAssertEqual(((error as? DatabaseError)?.code ?? 0) & 0xff, SQLITE_BUSY, "\(error)")
        }

        try other.execute("COMMIT")
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(names.contains("app.sqlite"))
        XCTAssertFalse(names.contains { $0.hasSuffix(".bak") }, "\(names)")
        XCTAssertEqual(try other.query("SELECT COUNT(*) AS n FROM profiles")[0].integer("n"), 1, "data kept")
    }

    func testANewerSchemaIsRefusedAndNotMoved() throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("app.sqlite")
        do {
            let db = try Database(path: file.path)
            try db.setUserVersion(BrowserStore.schemaVersion + 1)
        }

        XCTAssertThrowsError(try BrowserStore.open(at: file)) { error in
            XCTAssertEqual(error as? BrowserStoreError,
                           .newerVersion(found: BrowserStore.schemaVersion + 1, supported: BrowserStore.schemaVersion))
        }

        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertFalse(names.contains { $0.hasSuffix(".bak") }, "\(names)")
        XCTAssertEqual(try Database(path: file.path).userVersion(), BrowserStore.schemaVersion + 1)
    }
}
```

- [ ] **Step 3: Run the tests to verify they fail**

Run: `cd Packages/UsunCore && swift test --filter BrowserStoreTests`
Expected: compile error `cannot find 'BrowserStore' in scope`.

- [ ] **Step 4: Implement `BrowserStore.swift`**

```swift
import Foundation
import SQLite3

public enum BrowserStoreError: Error, Equatable, CustomStringConvertible {
    /// The file was written by a newer Usun Browser (its schema is newer than this one knows).
    /// It is left untouched.
    case newerVersion(found: Int, supported: Int)

    public var description: String {
        switch self {
        case .newerVersion(let found, let supported):
            return "The data was saved by a newer version of Usun Browser (schema \(found); this version reads up to \(supported))."
        }
    }
}

/// Everything Usun Browser saves in `app.sqlite`: profiles, tabs (open and archived)
/// and small settings. Use it from the main thread.
public final class BrowserStore {
    public let database: Database
    static let schemaVersion = 1

    public init(database: Database) throws {
        self.database = database
        try migrate()
    }

    /// Opens the store at `url`, creating it if needed.
    ///
    /// Only a file that is positively damaged (SQLite says it is corrupt or not a database,
    /// or the integrity check finds problems) is replaced: it is moved, with its `-wal` and
    /// `-shm` files, to "<name>.<yyyyMMdd-HHmmss>.bak" (never overwriting an older backup)
    /// and a fresh store is created. `backup` is then that file's URL, so the app can tell
    /// the user. Every other error (the file is locked or unreadable, the disk is full, the
    /// schema is newer: `BrowserStoreError.newerVersion`) is thrown and the file is left alone.
    public static func open(at url: URL) throws -> (store: BrowserStore, backup: URL?) {
        try open(at: url, now: Date())
    }

    static func open(at url: URL, now: Date) throws -> (store: BrowserStore, backup: URL?) {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        do {
            return (try openChecked(url), nil)
        } catch let damage as DamagedFile {
            NSLog("Usun: %@ is damaged (%@); moving it aside", url.path, damage.reason)
        }
        let moved = try moveAside(url, now: now)
        do {
            return (try openChecked(url), moved.backup)
        } catch {
            // Put the original back rather than leave the user with neither. Remove every
            // file the failed attempt made first: a stray -wal must never be paired with it.
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(atPath: url.path + suffix)
            }
            for (original, backup) in moved.files {
                try? FileManager.default.moveItem(at: backup, to: original)
            }
            throw error
        }
    }

    /// Thrown by `openChecked` only when there is positive evidence that the file is damaged.
    private struct DamagedFile: Error, CustomStringConvertible {
        let reason: String
        var description: String { "damaged database: \(reason)" }
    }

    private static func openChecked(_ url: URL) throws -> BrowserStore {
        let database: Database
        do {
            database = try Database(path: url.path)
            guard try database.integrityCheck() else { throw DamagedFile(reason: "integrity check failed") }
        } catch let error as DatabaseError where error.isCorruption {
            throw DamagedFile(reason: "\(error)")
        }
        // A newer schema is not damage: refuse before changing anything in the file.
        let version = try database.userVersion()
        guard version <= schemaVersion else {
            throw BrowserStoreError.newerVersion(found: version, supported: schemaVersion)
        }
        let mode = try database.query("PRAGMA journal_mode = WAL").first?.text("journal_mode")
        if mode?.lowercased() != "wal" {
            // Some volumes (network shares, some external disks) refuse WAL. The default
            // rollback journal is just as safe, only slower: carry on in that mode.
            NSLog("Usun: %@ stays in journal mode %@ (WAL refused)", url.path, mode ?? "unknown")
        }
        try database.execute("PRAGMA synchronous = NORMAL")
        return try BrowserStore(database: database)
    }

    /// Moves the damaged file and its `-wal`/`-shm` files (they hold its latest commits) to
    /// a backup name that isn't taken. Returns the backup and the moves made, to undo them.
    private static func moveAside(_ url: URL, now: Date) throws -> (backup: URL, files: [(URL, URL)]) {
        let files = FileManager.default
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: now)
        let directory = url.deletingLastPathComponent()
        var backup = directory.appendingPathComponent("\(url.lastPathComponent).\(stamp).bak")
        var attempt = 1
        while ["", "-wal", "-shm"].contains(where: { files.fileExists(atPath: backup.path + $0) }) {
            attempt += 1
            backup = directory.appendingPathComponent("\(url.lastPathComponent).\(stamp)-\(attempt).bak")
        }

        var moved: [(URL, URL)] = []
        do {
            for suffix in ["", "-wal", "-shm"] {
                let from = URL(fileURLWithPath: url.path + suffix)
                let to = URL(fileURLWithPath: backup.path + suffix)
                guard suffix.isEmpty || files.fileExists(atPath: from.path) else { continue }
                try files.moveItem(at: from, to: to)
                moved.append((from, to))
            }
        } catch {
            for (from, to) in moved.reversed() { try? files.moveItem(at: to, to: from) }
            throw error
        }
        return (backup, moved)
    }

    private func migrate() throws {
        let version = try database.userVersion()
        guard version <= Self.schemaVersion else {
            throw BrowserStoreError.newerVersion(found: version, supported: Self.schemaVersion)
        }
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
        Self.decode(try database.query("SELECT * FROM profiles ORDER BY position, id"), Self.profile)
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
        Self.decode(try database.query("""
            SELECT * FROM tabs WHERE profile_id = ? AND section != 'archived'
            ORDER BY CASE section WHEN 'pinned' THEN 0 ELSE 1 END, position
            """, [.text(profileID)]), Self.tab)
    }

    /// The profile's archived tabs, most recently used first.
    public func archivedTabs(profileID: String) throws -> [TabRecord] {
        Self.decode(try database.query(
            "SELECT * FROM tabs WHERE profile_id = ? AND section = 'archived' ORDER BY last_active DESC",
            [.text(profileID)]
        ), Self.tab)
    }

    /// Replaces the profile's Pinned and Today tabs with `tabs`; archived tabs are kept.
    /// Throws, changing nothing, if a tab's id is already used by an archived tab or by
    /// another profile's tab.
    public func replaceOpenTabs(profileID: String, with tabs: [TabRecord]) throws {
        Self.checkOpen(tabs, profileID: profileID)
        try database.transaction {
            try database.query(
                "DELETE FROM tabs WHERE profile_id = ? AND section != 'archived'", [.text(profileID)]
            )
            for tab in tabs {
                try insert(tab)
            }
        }
    }

    /// In one transaction: moves `tabs` to the archive and replaces the profile's Pinned and
    /// Today tabs with `open` (the tabs left in the window). Archived tabs keep their URL
    /// and title so they stay searchable. If anything fails, nothing changes.
    public func archive(_ tabs: [TabRecord], keepingOpen open: [TabRecord], profileID: String) throws {
        let openIDs = Set(open.map(\.id))
        precondition(Set(tabs.map(\.id)).count == tabs.count, "duplicate tab ids")
        for tab in tabs {
            precondition(tab.profileID == profileID, "tab \(tab.id) belongs to profile \(tab.profileID)")
            precondition(!openIDs.contains(tab.id), "tab \(tab.id) can't be archived and open")
        }
        try database.transaction {
            for tab in tabs {
                var archived = tab
                archived.section = .archived
                archived.position = 0
                // Only this profile's row is replaced; another profile's row with the same
                // id makes the insert fail.
                try database.query(
                    "DELETE FROM tabs WHERE id = ? AND profile_id = ?", [.text(tab.id), .text(profileID)]
                )
                try insert(archived)
            }
            try replaceOpenTabs(profileID: profileID, with: open)
        }
    }

    private static func checkOpen(_ tabs: [TabRecord], profileID: String) {
        precondition(Set(tabs.map(\.id)).count == tabs.count, "duplicate tab ids")
        for tab in tabs {
            precondition(tab.profileID == profileID, "tab \(tab.id) belongs to profile \(tab.profileID)")
            precondition(tab.section != .archived, "use archive(_:keepingOpen:profileID:) for archived tabs")
        }
    }

    /// A plain INSERT: a tab whose id is taken makes it throw (and the transaction roll back).
    private func insert(_ tab: TabRecord) throws {
        try database.query("""
            INSERT INTO tabs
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

    private struct UnreadableRow: Error, CustomStringConvertible {
        let description: String
    }

    /// Decodes each row; a row that can't be read is logged and skipped.
    private static func decode<T>(_ rows: [Row], _ read: (Row) throws -> T) -> [T] {
        rows.compactMap { row in
            do {
                return try read(row)
            } catch {
                NSLog("Usun: skipped an unreadable row (id %@): %@", row.text("id") ?? "?", "\(error)")
                return nil
            }
        }
    }

    private static func text(_ row: Row, _ column: String) throws -> String {
        guard let value = row.text(column) else { throw UnreadableRow(description: "\(column) is not text") }
        return value
    }

    private static func integer(_ row: Row, _ column: String) throws -> Int {
        guard let value = row.integer(column) else { throw UnreadableRow(description: "\(column) is not an integer") }
        return Int(value)
    }

    private static func date(_ row: Row, _ column: String) throws -> Date {
        guard let value = row.real(column) else { throw UnreadableRow(description: "\(column) is not a number") }
        return Date(timeIntervalSinceReferenceDate: value)
    }

    private static func profile(_ row: Row) throws -> ProfileRecord {
        ProfileRecord(
            id: try text(row, "id"), name: try text(row, "name"), icon: try text(row, "icon"),
            color: try text(row, "color"), position: try integer(row, "position")
        )
    }

    private static func tab(_ row: Row) throws -> TabRecord {
        let sectionName = try text(row, "section")
        guard let section = TabSection(rawValue: sectionName) else {
            throw UnreadableRow(description: "unknown section \(sectionName)")
        }
        return TabRecord(
            id: try text(row, "id"), profileID: try text(row, "profile_id"), section: section,
            position: try integer(row, "position"), url: try text(row, "url"), title: try text(row, "title"),
            customTitle: row.text("custom_title"),
            lastActive: try date(row, "last_active"), created: try date(row, "created")
        )
    }
}
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `swift test --filter BrowserStoreTests`
Expected: `Executed 18 tests, with 0 failures`

- [ ] **Step 6: Commit**

```bash
cd /Users/galt/galt-tools/browser
git add Packages/UsunCore
git commit -m "feat(core): BrowserStore with profiles, tabs, settings and corrupt-file recovery"
```

---

### Task 3: `TabList` (sidebar order and tab rules)

**Files:**
- Create: `Packages/UsunCore/Sources/UsunCore/TabList.swift`
- Test: `Packages/UsunCore/Tests/UsunCoreTests/TabListTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import XCTest
@testable import UsunCore

final class TabListTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func tab(_ id: String, _ section: TabSection = .today, _ position: Int = 0) -> TabRecord {
        TabRecord(id: id, profileID: "personal", section: section, position: position,
                  url: "https://example.com/\(id)", lastActive: t0, created: t0)
    }

    private func ids(_ list: TabList) -> [String] { list.all.map(\.id) }

    func testInitPutsPinnedFirstAndRenumbers() {
        let list = TabList([tab("b", .today, 5), tab("p", .pinned, 3), tab("a", .today, 2)])
        XCTAssertEqual(ids(list), ["p", "a", "b"])
        XCTAssertEqual(list.pinned.map(\.position), [0])
        XCTAssertEqual(list.today.map(\.position), [0, 1])
    }

    func testInitIgnoresArchivedTabs() {
        XCTAssertEqual(ids(TabList([tab("x", .archived), tab("a")])), ["a"])
    }

    func testAddAppendsToToday() {
        var list = TabList([tab("a")])
        list.add(tab("x", .pinned))
        XCTAssertEqual(ids(list), ["a", "x"])
        XCTAssertEqual(list.tab(id: "x")?.section, .today)
        XCTAssertEqual(list.tab(id: "x")?.position, 1)
    }

    func testAddIgnoresATabThatIsAlreadyInTheList() {
        var list = TabList([tab("a", .today, 0), tab("b", .today, 1)])
        var again = tab("a")
        again.title = "Duplicate"
        list.add(again)
        list.add(again, after: "b")
        XCTAssertEqual(ids(list), ["a", "b"])
        XCTAssertEqual(list.tab(id: "a")?.title, "")
    }

    func testAddAfterATodayTabPutsTheTabNextToItsOpener() {
        var list = TabList([tab("p", .pinned, 0), tab("a", .today, 0), tab("b", .today, 1)])
        list.add(tab("x"), after: "a")
        list.add(tab("y"), after: "b")
        XCTAssertEqual(list.pinned.map(\.id), ["p"])
        XCTAssertEqual(list.today.map(\.id), ["a", "x", "b", "y"])
    }

    func testAddAfterAPinnedTabPutsTheTabAtTheTopOfToday() {
        var list = TabList([tab("p", .pinned, 0), tab("q", .pinned, 1), tab("a", .today, 0)])
        list.add(tab("x"), after: "q")
        list.add(tab("y"), after: "p")
        XCTAssertEqual(list.pinned.map(\.id), ["p", "q"])
        XCTAssertEqual(list.today.map(\.id), ["y", "x", "a"])
        XCTAssertEqual(list.today.map(\.position), [0, 1, 2])
        XCTAssertEqual(list.tab(id: "x")?.section, .today)
    }

    func testRemoveReturnsTheTabAndRenumbers() {
        var list = TabList([tab("a", .today, 0), tab("b", .today, 1), tab("c", .today, 2)])
        XCTAssertEqual(list.remove(id: "b")?.id, "b")
        XCTAssertNil(list.remove(id: "nope"))
        XCTAssertEqual(list.today.map(\.position), [0, 1])
    }

    func testMoveWithinAndAcrossSections() {
        var list = TabList([tab("a", .today, 0), tab("b", .today, 1), tab("c", .today, 2)])
        list.move(id: "c", to: .today, index: 0)
        XCTAssertEqual(ids(list), ["c", "a", "b"])
        list.move(id: "a", to: .pinned, index: 0)
        XCTAssertEqual(list.pinned.map(\.id), ["a"])
        XCTAssertEqual(list.today.map(\.id), ["c", "b"])
        XCTAssertEqual(list.tab(id: "a")?.section, .pinned)
    }

    func testMoveClampsTheIndex() {
        var list = TabList([tab("a", .today, 0), tab("b", .today, 1)])
        list.move(id: "a", to: .today, index: 99)
        XCTAssertEqual(ids(list), ["b", "a"])
        list.move(id: "a", to: .today, index: -5)
        XCTAssertEqual(ids(list), ["a", "b"])
    }

    func testUpdateChangesContentButNotPlace() {
        var list = TabList([tab("a", .today, 0), tab("b", .today, 1)])
        list.update(id: "b") { tab in
            tab.title = "New"
            tab.section = .pinned
            tab.position = 0
            tab.id = "zzz"
            tab.profileID = "other"
        }
        XCTAssertEqual(list.tab(id: "b")?.title, "New")
        XCTAssertEqual(list.tab(id: "b")?.section, .today)
        XCTAssertEqual(list.tab(id: "b")?.profileID, "personal")
        XCTAssertEqual(ids(list), ["a", "b"])
    }

    func testShortcutNumbersPickTabsOneToEightAndNineIsLast() {
        let ten = TabList((0..<10).map { tab("t\($0)", .today, $0) })
        XCTAssertEqual(ten.tab(forShortcut: 1)?.id, "t0")
        XCTAssertEqual(ten.tab(forShortcut: 8)?.id, "t7")
        XCTAssertEqual(ten.tab(forShortcut: 9)?.id, "t9")

        let three = TabList([tab("a", .pinned, 0), tab("b", .today, 0), tab("c", .today, 1)])
        XCTAssertEqual(three.tab(forShortcut: 1)?.id, "a")
        XCTAssertNil(three.tab(forShortcut: 5))
        XCTAssertEqual(three.tab(forShortcut: 9)?.id, "c")
        XCTAssertNil(three.tab(forShortcut: 0))
    }

    func testNeighborWrapsAround() {
        let list = TabList([tab("a", .pinned, 0), tab("b", .today, 0), tab("c", .today, 1)])
        XCTAssertEqual(list.neighbor(of: "a", offset: 1)?.id, "b")
        XCTAssertEqual(list.neighbor(of: "c", offset: 1)?.id, "a")
        XCTAssertEqual(list.neighbor(of: "a", offset: -1)?.id, "c")
        XCTAssertNil(list.neighbor(of: "nope", offset: 1))
    }

    func testSelectionAfterRemovingPrefersTheTabBelowThenAbove() {
        let list = TabList([tab("p", .pinned, 0), tab("a", .today, 0), tab("b", .today, 1)])
        XCTAssertEqual(list.selectionAfterRemoving(id: "p"), "a")
        XCTAssertEqual(list.selectionAfterRemoving(id: "a"), "b")
        XCTAssertEqual(list.selectionAfterRemoving(id: "b"), "a")
        XCTAssertNil(TabList([tab("only")]).selectionAfterRemoving(id: "only"))
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd Packages/UsunCore && swift test --filter TabListTests`
Expected: compile error `cannot find 'TabList' in scope`.

- [ ] **Step 3: Implement `TabList.swift`**

```swift
import Foundation

/// The Pinned and Today tabs of one window, in sidebar order. Positions are always
/// 0…n-1 within each section and every tab's `section` matches the array it is in.
public struct TabList: Equatable, Sendable {
    public private(set) var pinned: [TabRecord] = []
    public private(set) var today: [TabRecord] = []

    /// Archived tabs in `tabs` are ignored (they are not in the sidebar).
    public init(_ tabs: [TabRecord] = []) {
        pinned = tabs.filter { $0.section == .pinned }.sorted { $0.position < $1.position }
        today = tabs.filter { $0.section == .today }.sorted { $0.position < $1.position }
        renumber()
    }

    /// Every tab in sidebar order: Pinned, then Today.
    public var all: [TabRecord] { pinned + today }

    public var isEmpty: Bool { pinned.isEmpty && today.isEmpty }

    public func tab(id: String) -> TabRecord? {
        pinned.first { $0.id == id } ?? today.first { $0.id == id }
    }

    public func contains(id: String) -> Bool {
        tab(id: id) != nil
    }

    /// Adds a tab to Today: at the end, or next to the tab that opened it (`afterID`).
    /// Opened from a Today tab, it goes right after that tab; opened from a pinned tab, it
    /// goes to the top of Today (new tabs are never pinned). A tab whose id is already in
    /// the list is ignored.
    public mutating func add(_ tab: TabRecord, after afterID: String? = nil) {
        guard !contains(id: tab.id) else { return }
        var tab = tab
        if let afterID, let anchor = self.tab(id: afterID) {
            tab.section = .today
            insert(tab, at: anchor.section == .pinned ? 0 : anchor.position + 1)
        } else {
            tab.section = .today
            today.append(tab)
        }
        renumber()
    }

    @discardableResult
    public mutating func remove(id: String) -> TabRecord? {
        if let index = pinned.firstIndex(where: { $0.id == id }) {
            let tab = pinned.remove(at: index)
            renumber()
            return tab
        }
        if let index = today.firstIndex(where: { $0.id == id }) {
            let tab = today.remove(at: index)
            renumber()
            return tab
        }
        return nil
    }

    /// Moves a tab so it ends up at `index` in `section` (clamped to the valid range).
    public mutating func move(id: String, to section: TabSection, index: Int) {
        precondition(section != .archived, "archived tabs are not in a TabList")
        guard var tab = remove(id: id) else { return }
        tab.section = section
        insert(tab, at: index)
        renumber()
    }

    /// Changes a tab's content (URL, titles, dates). Its id, profile, section and position stay.
    public mutating func update(id: String, _ change: (inout TabRecord) -> Void) {
        if let index = pinned.firstIndex(where: { $0.id == id }) {
            pinned[index] = Self.updated(pinned[index], change)
        } else if let index = today.firstIndex(where: { $0.id == id }) {
            today[index] = Self.updated(today[index], change)
        }
    }

    /// ⌘1…⌘8 pick that tab in sidebar order; ⌘9 always picks the last one.
    public func tab(forShortcut number: Int) -> TabRecord? {
        let tabs = all
        guard !tabs.isEmpty, (1...9).contains(number) else { return nil }
        if number == 9 { return tabs.last }
        return number <= tabs.count ? tabs[number - 1] : nil
    }

    /// The tab `offset` places away from `id` in sidebar order, wrapping around.
    public func neighbor(of id: String, offset: Int) -> TabRecord? {
        let tabs = all
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return nil }
        let count = tabs.count
        return tabs[((index + offset) % count + count) % count]
    }

    /// The tab to select after closing `id`: the one below it, else the one above.
    public func selectionAfterRemoving(id: String) -> String? {
        let tabs = all
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return nil }
        if index + 1 < tabs.count { return tabs[index + 1].id }
        return index > 0 ? tabs[index - 1].id : nil
    }

    private mutating func insert(_ tab: TabRecord, at index: Int) {
        if tab.section == .pinned {
            pinned.insert(tab, at: min(max(index, 0), pinned.count))
        } else {
            today.insert(tab, at: min(max(index, 0), today.count))
        }
    }

    private mutating func renumber() {
        for index in pinned.indices {
            pinned[index].position = index
            pinned[index].section = .pinned
        }
        for index in today.indices {
            today[index].position = index
            today[index].section = .today
        }
    }

    private static func updated(_ tab: TabRecord, _ change: (inout TabRecord) -> Void) -> TabRecord {
        var copy = tab
        change(&copy)
        copy.id = tab.id
        copy.profileID = tab.profileID
        copy.section = tab.section
        copy.position = tab.position
        return copy
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter TabListTests`
Expected: `Executed 13 tests, with 0 failures`

- [ ] **Step 5: Commit**

```bash
cd /Users/galt/galt-tools/browser
git add Packages/UsunCore
git commit -m "feat(core): TabList for sidebar order, moves, shortcuts and selection"
```

---

### Task 4: `ClosedTabStack` and `TabArchiver`

**Files:**
- Create: `Packages/UsunCore/Sources/UsunCore/ClosedTabStack.swift`, `Packages/UsunCore/Sources/UsunCore/TabArchiver.swift`
- Test: `Packages/UsunCore/Tests/UsunCoreTests/ClosedTabStackTests.swift`, `Packages/UsunCore/Tests/UsunCoreTests/TabArchiverTests.swift`

- [ ] **Step 1: Write the failing tests**

`ClosedTabStackTests.swift`:

```swift
import XCTest
@testable import UsunCore

final class ClosedTabStackTests: XCTestCase {
    private func tab(_ id: String, url: String? = nil) -> TabRecord {
        let date = Date(timeIntervalSinceReferenceDate: 0)
        return TabRecord(id: id, profileID: "personal", url: url ?? "https://example.com/\(id)",
                         lastActive: date, created: date)
    }

    func testPopsNewestFirst() {
        var stack = ClosedTabStack()
        stack.push(tab("a"))
        stack.push(tab("b"))
        XCTAssertEqual(stack.pop()?.id, "b")
        XCTAssertEqual(stack.pop()?.id, "a")
        XCTAssertNil(stack.pop())
        XCTAssertTrue(stack.isEmpty)
    }

    func testBlankTabsAreNotRemembered() {
        var stack = ClosedTabStack()
        stack.push(tab("blank", url: "about:blank"))
        stack.push(tab("empty", url: ""))
        XCTAssertTrue(stack.isEmpty)
    }

    func testKeepsOnlyTheNewestUpToTheLimit() {
        var stack = ClosedTabStack(limit: 2)
        stack.push(tab("a"))
        stack.push(tab("b"))
        stack.push(tab("c"))
        XCTAssertEqual(stack.pop()?.id, "c")
        XCTAssertEqual(stack.pop()?.id, "b")
        XCTAssertNil(stack.pop())
    }
}
```

`TabArchiverTests.swift`:

```swift
import XCTest
@testable import UsunCore

final class TabArchiverTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func tab(_ id: String, _ section: TabSection, idleHours: Double, position: Int) -> TabRecord {
        let lastActive = now.addingTimeInterval(-idleHours * 3600)
        return TabRecord(id: id, profileID: "personal", section: section, position: position,
                         url: "https://example.com/\(id)", lastActive: lastActive, created: lastActive)
    }

    func testArchivesTodayTabsIdleForTwelveHours() {
        let list = TabList([
            tab("old", .today, idleHours: 13, position: 0),
            tab("edge", .today, idleHours: 12, position: 1),
            tab("fresh", .today, idleHours: 11.9, position: 2),
        ])
        XCTAssertEqual(TabArchiver.idsToArchive(in: list, selectedID: nil, now: now), ["old", "edge"])
    }

    func testNeverArchivesPinnedTabs() {
        let list = TabList([tab("pin", .pinned, idleHours: 500, position: 0)])
        XCTAssertEqual(TabArchiver.idsToArchive(in: list, selectedID: nil, now: now), [])
    }

    func testNeverArchivesTheSelectedTab() {
        let list = TabList([tab("old", .today, idleHours: 50, position: 0)])
        XCTAssertEqual(TabArchiver.idsToArchive(in: list, selectedID: "old", now: now), [])
    }

    func testIntervalCanBeChanged() {
        let list = TabList([tab("a", .today, idleHours: 2, position: 0)])
        XCTAssertEqual(TabArchiver.idsToArchive(in: list, selectedID: nil, now: now, interval: 3600), ["a"])
    }
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd Packages/UsunCore && swift test --filter "ClosedTabStackTests|TabArchiverTests"`
Expected: compile errors `cannot find 'ClosedTabStack'` and `cannot find 'TabArchiver'`.

- [ ] **Step 3: Implement `ClosedTabStack.swift`**

```swift
import Foundation

/// Recently closed tabs for "Reopen Closed Tab" (⌘⇧T), newest last, at most `limit`.
public struct ClosedTabStack: Sendable {
    public let limit: Int
    public private(set) var tabs: [TabRecord] = []

    public init(limit: Int = 25) {
        precondition(limit >= 0, "limit must not be negative")
        self.limit = limit
    }

    public var isEmpty: Bool { tabs.isEmpty }

    /// Remembers a closed tab. Blank tabs are not worth reopening and are skipped.
    public mutating func push(_ tab: TabRecord) {
        guard !tab.url.isEmpty, tab.url != "about:blank" else { return }
        tabs.append(tab)
        if tabs.count > limit {
            tabs.removeFirst(tabs.count - limit)
        }
    }

    public mutating func pop() -> TabRecord? {
        tabs.popLast()
    }
}
```

- [ ] **Step 4: Implement `TabArchiver.swift`**

```swift
import Foundation

/// The Today-tab cleanup rule (spec §6.2): a Today tab that has not been shown for
/// `interval` is archived. Pinned tabs and the selected tab are never archived.
public enum TabArchiver {
    public static let defaultInterval: TimeInterval = 12 * 60 * 60

    public static func idsToArchive(
        in list: TabList,
        selectedID: String?,
        now: Date,
        interval: TimeInterval = defaultInterval
    ) -> [String] {
        list.today
            .filter { $0.id != selectedID && now.timeIntervalSince($0.lastActive) >= interval }
            .map(\.id)
    }
}
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `swift test --filter "ClosedTabStackTests|TabArchiverTests"`
Expected: `Executed 7 tests, with 0 failures`

- [ ] **Step 6: Commit**

```bash
cd /Users/galt/galt-tools/browser
git add Packages/UsunCore
git commit -m "feat(core): closed-tab history and the 12-hour archive rule"
```

---

### Task 5: Smoke scenarios in `SmokeConfig`

**Files:**
- Modify: `Packages/UsunCore/Sources/UsunCore/SmokeConfig.swift`
- Test: `Packages/UsunCore/Tests/UsunCoreTests/SmokeConfigTests.swift`

- [ ] **Step 1: Add the failing tests** to the end of the `SmokeConfigTests` class (before its closing `}`)

```swift
    func testScenarioDefaultsToPage() throws {
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: full)).scenario, .page)
    }

    func testParsesSessionScenarios() throws {
        var env = full
        env["USUN_SMOKE_SCENARIO"] = "session-write"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .sessionWrite)
        env["USUN_SMOKE_SCENARIO"] = "session-check"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .sessionCheck)
    }

    func testUnknownScenarioIsAConfigurationError() {
        var env = full
        env["USUN_SMOKE_SCENARIO"] = "nonsense"
        XCTAssertNil(SmokeConfig(environment: env))
    }
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd Packages/UsunCore && swift test --filter SmokeConfigTests`
Expected: compile error `value of type 'SmokeConfig' has no member 'scenario'`.

- [ ] **Step 3: Add the scenario to `SmokeConfig.swift`**

Make these three changes to `SmokeConfig.swift`:

1. Add this enum inside `public struct SmokeConfig`, right after the opening line of the struct:

```swift
    /// What the smoke run does (USUN_SMOKE_SCENARIO, default "page").
    public enum Scenario: String, Sendable, Equatable {
        /// Load `url`; pass when the page's title becomes `expectedTitle`.
        case page
        /// Load `url` (title "Usun Smoke OK"), then open tab-two.html (same folder) in a
        /// new tab; pass when its title becomes `expectedTitle`. The app saves both tabs on quit.
        case sessionWrite = "session-write"
        /// Run on the data folder of a session-write run: the two tabs must be restored
        /// (second one selected, first one not loaded); pass when the selected tab's
        /// title becomes `expectedTitle`.
        case sessionCheck = "session-check"
    }
```

2. Add the stored property next to the others:

```swift
    public let scenario: Scenario
```

3. In `init?(environment:)`, before the closing brace, add:

```swift
        guard let scenario = Scenario(rawValue: environment["USUN_SMOKE_SCENARIO"] ?? "page") else {
            return nil
        }
        self.scenario = scenario
```

Also update the doc comment above the struct so its list of variables includes `USUN_SMOKE_SCENARIO (page, session-write or session-check; default page)`.

- [ ] **Step 4: Run the whole core suite**

Run: `swift test`
Expected: `Executed 81 tests, with 0 failures`. That is 28 from Plan 1, plus 12 Database, 18 BrowserStore, 13 TabList, 3 ClosedTabStack, 4 TabArchiver and 3 SmokeConfig.

- [ ] **Step 5: Commit**

```bash
cd /Users/galt/galt-tools/browser
git add Packages/UsunCore
git commit -m "feat(core): smoke scenarios for session save and restore"
```

---

### Task 6: Engine — graceful close, focus, zoom, favicons, crashes, new-tab requests

**Files:**
- Create: `App/Sources/Engine/UBStrings.h`
- Modify (full replacement): `App/Sources/Engine/UBTab.h`, `App/Sources/Engine/UBTab+Internal.h`, `App/Sources/Engine/UBTab.mm`, `App/Sources/Engine/UBTabClient.h`, `App/Sources/Engine/UBTabClient.mm`

These APIs were checked against the CEF 158 headers:
- `CefBrowserHost::CloseBrowser(bool)`, `SetFocus`, `CanZoom` / `Zoom(cef_zoom_command_t)` (Chromium's preset zoom steps);
- `CefBrowserHost::WasHidden` is **not** used: `cef_browser.h` says it is "only used when window rendering is disabled". Our browsers are windowed; a background tab's view is just removed from the window, and Chromium then reports the page as hidden;
- `CefRequestHandler::OnOpenURLFromTab(browser, frame, target_url, WindowOpenDisposition, bool user_gesture)`: ⌘-click and middle-click on a link arrive here, not in `OnBeforePopup`;
- `DownloadImage(url, is_favicon, max_image_size, bypass_cache, CefDownloadImageCallback)`, whose callback runs on the UI thread;
- `CefImage::IsEmpty` / `GetAsPNG(scale, transparency, w&, h&)`;
- `CefDisplayHandler::OnFaviconURLChange(browser, const std::vector<CefString>&)`;
- `CefRequestHandler::OnRenderProcessTerminated(browser, TerminationStatus, int, const CefString&)`;
- `CEF_WOD_NEW_BACKGROUND_TAB`.

The app keeps building after this task, because Swift still uses only the old API. Task 7 uses the new one.

- [ ] **Step 1: Create `UBStrings.h`** (one string helper, shared by the engine files)

```objc
#pragma once

#import <Foundation/Foundation.h>

#include "include/internal/cef_string.h"

/// A CEF string as an NSString (empty if it is not valid UTF-8).
inline NSString* ToNSString(const CefString& value) {
  return [NSString stringWithUTF8String:value.ToString().c_str()] ?: @"";
}
```

- [ ] **Step 2: Replace `UBTab.h`**

```objc
#import <AppKit/AppKit.h>

@class UBProfileContext;
@class UBTab;

NS_ASSUME_NONNULL_BEGIN

/// Chromium's preset zoom steps (the same ones as Chrome's ⌘+ / ⌘- / ⌘0).
typedef NS_ENUM(NSInteger, UBZoomCommand) {
  UBZoomCommandZoomOut,
  UBZoomCommandResetZoom,
  UBZoomCommandZoomIn,
};

@protocol UBTabDelegate <NSObject>
/// Called on the main thread whenever url, title, loading, history, favicon or crash
/// state changes.
- (void)tabDidChangeState:(UBTab*)tab;
@optional
/// Called on the main thread once the browser has closed, for any reason (tab closed,
/// app quitting, or Chromium closing it). The tab is dead afterwards.
- (void)tabDidClose:(UBTab*)tab;
/// The user asked the page to open `url` in a new tab: a target=_blank link, ⌘-click,
/// middle-click, or window.open right after a click. Only http, https and about:blank
/// URLs arrive here; popups without a user gesture are blocked. `background` is YES for
/// ⌘-click and middle-click. If this is not implemented, the URL loads in this tab.
- (void)tab:(UBTab*)tab wantsNewTabWithURL:(NSString*)url background:(BOOL)background;
/// The page's renderer process ended unexpectedly (crash, killed, out of memory).
/// `isCrashed` stays YES until the next reload or navigation (loadURL, back, forward).
- (void)tabRendererDidCrash:(UBTab*)tab;
@end

/// One Chromium browser. Put `view` in a window; it fills whatever frame you give it.
/// A background tab is simply a tab whose view is not in a window: windowed browsers have
/// no separate "hidden" switch (CefBrowserHost::WasHidden is for off-screen rendering only).
@interface UBTab : NSObject

- (instancetype)initWithURL:(NSString*)url
                    profile:(UBProfileContext*)profile NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property(nonatomic, weak, nullable) id<UBTabDelegate> delegate;
@property(nonatomic, readonly) NSView* view;
@property(nonatomic, readonly, copy) NSString* url;
@property(nonatomic, readonly, copy) NSString* title;
@property(nonatomic, readonly) BOOL isLoading;
@property(nonatomic, readonly) BOOL canGoBack;
@property(nonatomic, readonly) BOOL canGoForward;
/// True once the browser has closed, or if it could not be created at all.
@property(nonatomic, readonly) BOOL isClosed;
/// The page's icon, or nil until the page has one.
@property(nonatomic, readonly, nullable) NSImage* favicon;
/// YES after the renderer crashed, until the next reload or navigation.
@property(nonatomic, readonly) BOOL isCrashed;

/// loadURL, goBack and goForward also clear `isCrashed`: the page loads in a new renderer.
- (void)loadURL:(NSString*)url;
- (void)goBack;
- (void)goForward;
/// Reloads the page; also brings back a crashed page.
- (void)reload;
- (void)stopLoading;
/// Asks the page to close. It may show a "Leave site?" dialog and stay open; if it does
/// close, the delegate gets tabDidClose:. Use this when the user closes a tab.
- (void)requestClose;
/// Closes the browser without asking the page (window closing, quit, archiving).
/// Safe to call more than once.
- (void)close;
/// Gives keyboard focus to the page, e.g. after the user typed an address.
- (void)focusPage;
/// NO while the browser doesn't exist yet, or when the page is already at that limit
/// (fully zoomed in or out, or already at the default size for UBZoomCommandResetZoom).
- (BOOL)canZoom:(UBZoomCommand)command;
- (void)zoom:(UBZoomCommand)command;

@end

NS_ASSUME_NONNULL_END
```

- [ ] **Step 3: Replace `UBTab+Internal.h`**

```objc
#import "UBTab.h"

#include "include/cef_browser.h"

NS_ASSUME_NONNULL_BEGIN

/// Callbacks from UBTabClient (CEF's UI thread = the main thread).
@interface UBTab ()
@property(nonatomic, readwrite, copy) NSString* title;
@property(nonatomic, readwrite) BOOL isLoading;
@property(nonatomic, readwrite) BOOL canGoBack;
@property(nonatomic, readwrite) BOOL canGoForward;
@property(nonatomic, readwrite, nullable) NSImage* favicon;
@property(nonatomic, readwrite) BOOL isCrashed;

- (void)browserCreated:(CefRefPtr<CefBrowser>)browser;
- (void)browserClosed;
/// Called by UBEngine just before CefShutdown for a tab whose browser never reported
/// closing: drops the CEF objects so nothing is released after libcef is torn down.
- (void)releaseEngineObjects;
- (void)stateChanged;
/// The main frame's URL changed (clears the favicon when the site changes).
- (void)mainFrameURLChanged:(NSString*)url;
/// A user-initiated popup for an allowed URL (already filtered by UBTabClient).
- (void)popupRequestedWithURL:(NSString*)url background:(BOOL)background;
- (void)rendererTerminated;
- (void)faviconURLsChanged:(NSArray<NSString*>*)urls;
- (void)faviconLoaded:(NSImage*)icon forURL:(NSString*)url;
@end

NS_ASSUME_NONNULL_END
```

- [ ] **Step 4: Replace `UBTab.mm`**

```objc
#import "UBTab+Internal.h"
#import "UBEngine+Internal.h"
#import "UBProfileContext+Internal.h"
#import "UBStrings.h"
#import "UBTabClient.h"

#include "include/cef_image.h"
#include "include/cef_values.h"

namespace {

cef_zoom_command_t ToCefZoomCommand(UBZoomCommand command) {
  switch (command) {
    case UBZoomCommandZoomOut:
      return CEF_ZOOM_COMMAND_OUT;
    case UBZoomCommandResetZoom:
      return CEF_ZOOM_COMMAND_RESET;
    case UBZoomCommandZoomIn:
      return CEF_ZOOM_COMMAND_IN;
  }
  return CEF_ZOOM_COMMAND_RESET;
}

/// Favicons are fetched only from the web or inline data, never from local files.
BOOL IsFetchableIconURL(NSString* url) {
  NSString* scheme = [NSURL URLWithString:url].scheme.lowercaseString;
  return [scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"] ||
         [scheme isEqualToString:@"data"];
}

/// Receives one favicon download (on the UI thread) and hands the image to the tab.
class UBFaviconCallback : public CefDownloadImageCallback {
 public:
  explicit UBFaviconCallback(UBTab* tab) : tab_(tab) {}
  UBFaviconCallback(const UBFaviconCallback&) = delete;
  UBFaviconCallback& operator=(const UBFaviconCallback&) = delete;

  void OnDownloadImageFinished(const CefString& image_url,
                               int http_status_code,
                               CefRefPtr<CefImage> image) override {
    if (!image || image->IsEmpty()) {
      return;
    }
    int width = 0;
    int height = 0;
    CefRefPtr<CefBinaryValue> png = image->GetAsPNG(2.0f, true, width, height);
    if (!png) {
      png = image->GetAsPNG(1.0f, true, width, height);
    }
    if (!png || png->GetSize() == 0) {
      return;
    }
    NSMutableData* data = [NSMutableData dataWithLength:png->GetSize()];
    png->GetData(data.mutableBytes, data.length, 0);
    NSImage* icon = [[NSImage alloc] initWithData:data];
    if (icon) {
      [tab_ faviconLoaded:icon forURL:ToNSString(image_url)];
    }
  }

 private:
  __weak UBTab* tab_;
  IMPLEMENT_REFCOUNTING(UBFaviconCallback);
};

}  // namespace

@implementation UBTab {
  CefRefPtr<UBTabClient> _client;
  CefRefPtr<CefBrowser> _browser;
  NSString* _pendingURL;
  NSString* _faviconURL;  // icon being shown or downloaded
  BOOL _closing;
}

@synthesize url = _url;

- (instancetype)initWithURL:(NSString*)url profile:(UBProfileContext*)profile {
  if (!(self = [super init])) {
    return nil;
  }
  _view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 800, 600)];
  _view.autoresizesSubviews = YES;
  _url = [url copy];
  _title = @"";
  _client = new UBTabClient(self);

  CefWindowInfo window_info;
  window_info.SetAsChild((__bridge void*)_view, CefRect(0, 0, 800, 600));
  CefBrowserSettings browser_settings;
  bool created = CefBrowserHost::CreateBrowser(window_info, _client, url.UTF8String,
                                               browser_settings, nullptr,
                                               [profile requestContext]);
  if (created) {
    [UBEngine tabDidOpen:self];
  } else {
    // No browser will ever exist: a closed, empty tab that the engine does not track.
    NSLog(@"Usun: could not create a browser for %@", url);
    _client = nullptr;
    _closing = YES;
    _isClosed = YES;
  }
  return self;
}

- (void)loadURL:(NSString*)url {
  if (_browser) {
    [self clearCrashed];
    _browser->GetMainFrame()->LoadURL(url.UTF8String);
  } else {
    _pendingURL = [url copy];
  }
}

- (void)goBack {
  if (_browser && _browser->CanGoBack()) {
    [self clearCrashed];
    _browser->GoBack();
  }
}

- (void)goForward {
  if (_browser && _browser->CanGoForward()) {
    [self clearCrashed];
    _browser->GoForward();
  }
}

- (void)reload {
  if (!_browser) {
    return;
  }
  [self clearCrashed];
  _browser->Reload();
}

/// A navigation brings a crashed page back in a new renderer.
- (void)clearCrashed {
  if (self.isCrashed) {
    self.isCrashed = NO;
    [self stateChanged];
  }
}

- (void)stopLoading {
  if (_browser) _browser->StopLoad();
}

- (void)requestClose {
  if (_closing) {
    return;
  }
  if (!_browser) {
    [self close];  // not created yet: there is no page to ask
    return;
  }
  // Runs the page's onbeforeunload; the user may choose to stay. If the page closes,
  // DoClose and OnBeforeClose follow as usual.
  _browser->GetHost()->CloseBrowser(false);
}

- (void)close {
  if (_closing) {
    return;
  }
  _closing = YES;
  if (_browser) {
    _browser->GetHost()->CloseBrowser(true);
  }
  // Not created yet: browserCreated: closes it as soon as it exists.
}

- (void)focusPage {
  if (_browser) {
    _browser->GetHost()->SetFocus(true);
  }
}

- (BOOL)canZoom:(UBZoomCommand)command {
  return _browser && _browser->GetHost()->CanZoom(ToCefZoomCommand(command));
}

- (void)zoom:(UBZoomCommand)command {
  if (_browser) {
    _browser->GetHost()->Zoom(ToCefZoomCommand(command));
  }
}

#pragma mark - UBTabClient callbacks

- (void)browserCreated:(CefRefPtr<CefBrowser>)browser {
  _browser = browser;
  NSView* browserView = (__bridge NSView*)browser->GetHost()->GetWindowHandle();
  browserView.frame = _view.bounds;
  browserView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  if (_closing) {
    // close was called before the browser existed. Close it on the next run-loop
    // turn rather than from inside CEF's OnAfterCreated callback.
    CefRefPtr<CefBrowser> pending = browser;
    dispatch_async(dispatch_get_main_queue(), ^{
      pending->GetHost()->CloseBrowser(true);
    });
    return;
  }
  if (_pendingURL) {
    _browser->GetMainFrame()->LoadURL(_pendingURL.UTF8String);
    _pendingURL = nil;
  }
}

- (void)browserClosed {
  _browser = nullptr;
  _client = nullptr;
  _isClosed = YES;
  [UBEngine tabDidClose:self];
  id<UBTabDelegate> delegate = self.delegate;
  if ([delegate respondsToSelector:@selector(tabDidClose:)]) {
    [delegate tabDidClose:self];
  }
}

- (void)releaseEngineObjects {
  _browser = nullptr;
  _client = nullptr;
  _closing = YES;
  _isClosed = YES;
}

- (void)stateChanged {
  [self.delegate tabDidChangeState:self];
}

- (void)mainFrameURLChanged:(NSString*)url {
  NSString* oldHost = [NSURL URLWithString:_url].host;
  NSString* newHost = [NSURL URLWithString:url].host;
  _url = [url copy];
  if (!(oldHost && newHost && [oldHost isEqualToString:newHost])) {
    // Another site: its icon is not ours any more.
    self.favicon = nil;
    _faviconURL = nil;
  }
  [self stateChanged];
}

- (void)popupRequestedWithURL:(NSString*)url background:(BOOL)background {
  id<UBTabDelegate> delegate = self.delegate;
  if ([delegate respondsToSelector:@selector(tab:wantsNewTabWithURL:background:)]) {
    [delegate tab:self wantsNewTabWithURL:url background:background];
  } else {
    [self loadURL:url];
  }
}

- (void)rendererTerminated {
  self.isCrashed = YES;
  self.isLoading = NO;
  id<UBTabDelegate> delegate = self.delegate;
  if ([delegate respondsToSelector:@selector(tabRendererDidCrash:)]) {
    [delegate tabRendererDidCrash:self];
  }
  [self stateChanged];
}

- (void)faviconURLsChanged:(NSArray<NSString*>*)urls {
  NSString* chosen = nil;
  for (NSString* candidate in urls) {
    if (IsFetchableIconURL(candidate)) {
      chosen = candidate;
      break;
    }
  }
  if (!chosen || !_browser || [chosen isEqualToString:_faviconURL]) {
    return;
  }
  _faviconURL = chosen;
  // 32 px: a 16 pt icon on a Retina display.
  _browser->GetHost()->DownloadImage(chosen.UTF8String, true, 32, false,
                                     new UBFaviconCallback(self));
}

- (void)faviconLoaded:(NSImage*)icon forURL:(NSString*)url {
  if (![url isEqualToString:_faviconURL]) {
    return;  // an icon for a page we have left
  }
  self.favicon = icon;
  [self stateChanged];
}

@end
```

Note: `url` is still `readonly` in `UBTab.h`, and the internal header no longer redeclares it. `@synthesize url = _url;` gives the `_url` ivar that `mainFrameURLChanged:` sets directly.

- [ ] **Step 5: Replace `UBTabClient.h`**

```objc
#pragma once

#include <vector>

#include "include/cef_client.h"

@class UBTab;

/// Receives CEF callbacks for one UBTab and forwards them to it.
/// It serves exactly one browser: the first one created with it. Callbacks for any
/// other browser are ignored (popups are always cancelled, so there should never be one).
/// Requests to open a page elsewhere (target=_blank, window.open, ⌘-click, middle-click)
/// become new-tab requests to the UBTab.
class UBTabClient : public CefClient,
                    public CefLifeSpanHandler,
                    public CefLoadHandler,
                    public CefDisplayHandler,
                    public CefRequestHandler {
 public:
  explicit UBTabClient(UBTab* tab) : tab_(tab) {}
  UBTabClient(const UBTabClient&) = delete;
  UBTabClient& operator=(const UBTabClient&) = delete;

  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }

  // CefLifeSpanHandler
  bool OnBeforePopup(CefRefPtr<CefBrowser> browser,
                     CefRefPtr<CefFrame> frame,
                     int popup_id,
                     const CefString& target_url,
                     const CefString& target_frame_name,
                     WindowOpenDisposition target_disposition,
                     bool user_gesture,
                     const CefPopupFeatures& popupFeatures,
                     CefWindowInfo& windowInfo,
                     CefRefPtr<CefClient>& client,
                     CefBrowserSettings& settings,
                     CefRefPtr<CefDictionaryValue>& extra_info,
                     bool* no_javascript_access) override;
  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override;
  bool DoClose(CefRefPtr<CefBrowser> browser) override;
  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override;

  // CefDisplayHandler
  void OnAddressChange(CefRefPtr<CefBrowser> browser,
                       CefRefPtr<CefFrame> frame,
                       const CefString& url) override;
  void OnTitleChange(CefRefPtr<CefBrowser> browser,
                     const CefString& title) override;
  void OnFaviconURLChange(CefRefPtr<CefBrowser> browser,
                          const std::vector<CefString>& icon_urls) override;

  // CefLoadHandler
  void OnLoadingStateChange(CefRefPtr<CefBrowser> browser,
                            bool isLoading,
                            bool canGoBack,
                            bool canGoForward) override;

  // CefRequestHandler
  bool OnOpenURLFromTab(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefFrame> frame,
                        const CefString& target_url,
                        WindowOpenDisposition target_disposition,
                        bool user_gesture) override;
  void OnRenderProcessTerminated(CefRefPtr<CefBrowser> browser,
                                 TerminationStatus status,
                                 int error_code,
                                 const CefString& error_string) override;

 private:
  /// True only for the browser recorded in OnAfterCreated.
  bool IsOwnBrowser(CefRefPtr<CefBrowser> browser) const {
    return browser_id_ != 0 && browser->GetIdentifier() == browser_id_;
  }

  /// Asks the tab (on the next run-loop turn) to open `target_url` in a new tab, if the
  /// user asked for it and the URL may be opened. Returns true if it asked.
  bool RequestNewTab(CefRefPtr<CefBrowser> browser,
                     const CefString& target_url,
                     WindowOpenDisposition target_disposition,
                     bool user_gesture);

  __weak UBTab* tab_;
  int browser_id_ = 0;  // CEF browser ids start at 1; 0 = not created yet
  IMPLEMENT_REFCOUNTING(UBTabClient);
};
```

- [ ] **Step 6: Replace `UBTabClient.mm`**

```objc
#import "UBTabClient.h"
#import "UBStrings.h"
#import "UBTab+Internal.h"

#include "include/cef_parser.h"

namespace {
/// Only web pages (and a blank page) may be opened from a popup request.
bool IsAllowedPopupURL(const CefString& url) {
  if (url == "about:blank") {
    return true;
  }
  CefURLParts parts;
  if (!CefParseURL(url, parts)) {
    return false;
  }
  const std::string scheme = CefString(&parts.scheme).ToString();  // lower case
  return scheme == "http" || scheme == "https";
}
}  // namespace

bool UBTabClient::RequestNewTab(CefRefPtr<CefBrowser> browser,
                                const CefString& target_url,
                                WindowOpenDisposition target_disposition,
                                bool user_gesture) {
  if (!user_gesture || target_url.empty() || !IsAllowedPopupURL(target_url) ||
      !IsOwnBrowser(browser)) {
    return false;
  }
  const BOOL background = target_disposition == CEF_WOD_NEW_BACKGROUND_TAB;
  NSString* url = ToNSString(target_url);
  UBTab* tab = tab_;
  // Not from inside CEF's callback: the new tab creates another browser.
  dispatch_async(dispatch_get_main_queue(), ^{
    [tab popupRequestedWithURL:url background:background];
  });
  return true;
}

bool UBTabClient::OnBeforePopup(CefRefPtr<CefBrowser> browser,
                                CefRefPtr<CefFrame> frame,
                                int popup_id,
                                const CefString& target_url,
                                const CefString& target_frame_name,
                                WindowOpenDisposition target_disposition,
                                bool user_gesture,
                                const CefPopupFeatures& popupFeatures,
                                CefWindowInfo& windowInfo,
                                CefRefPtr<CefClient>& client,
                                CefBrowserSettings& settings,
                                CefRefPtr<CefDictionaryValue>& extra_info,
                                bool* no_javascript_access) {
  // Never let CEF create a native popup: by default it would share this client, and a
  // second browser here would break the one-browser-per-tab model. A popup the user
  // asked for becomes a request for a new tab; anything else is just blocked.
  RequestNewTab(browser, target_url, target_disposition, user_gesture);
  return true;  // cancel the native popup
}

void UBTabClient::OnAfterCreated(CefRefPtr<CefBrowser> browser) {
  if (browser_id_ != 0) {
    return;  // already serving a browser; ignore any other
  }
  browser_id_ = browser->GetIdentifier();
  [tab_ browserCreated:browser];
}

bool UBTabClient::DoClose(CefRefPtr<CefBrowser> browser) {
  if (!IsOwnBrowser(browser)) {
    return false;  // not ours: CEF's default
  }
  // Returning false would make CEF send performClose: to the whole NSWindow.
  // Instead detach this browser's view on the next run-loop turn (not inside
  // CEF's callback); that completes the close. The block keeps the view alive.
  NSView* view = (__bridge NSView*)browser->GetHost()->GetWindowHandle();
  dispatch_async(dispatch_get_main_queue(), ^{
    [view removeFromSuperview];
  });
  return true;
}

void UBTabClient::OnBeforeClose(CefRefPtr<CefBrowser> browser) {
  if (!IsOwnBrowser(browser)) {
    return;
  }
  [tab_ browserClosed];
}

void UBTabClient::OnAddressChange(CefRefPtr<CefBrowser> browser,
                                  CefRefPtr<CefFrame> frame,
                                  const CefString& url) {
  if (IsOwnBrowser(browser) && frame->IsMain()) {
    [tab_ mainFrameURLChanged:ToNSString(url)];
  }
}

void UBTabClient::OnTitleChange(CefRefPtr<CefBrowser> browser,
                                const CefString& title) {
  if (!IsOwnBrowser(browser)) {
    return;
  }
  tab_.title = ToNSString(title);
  [tab_ stateChanged];
}

void UBTabClient::OnFaviconURLChange(CefRefPtr<CefBrowser> browser,
                                     const std::vector<CefString>& icon_urls) {
  if (!IsOwnBrowser(browser)) {
    return;
  }
  NSMutableArray<NSString*>* urls = [NSMutableArray arrayWithCapacity:icon_urls.size()];
  for (const CefString& url : icon_urls) {
    [urls addObject:ToNSString(url)];
  }
  [tab_ faviconURLsChanged:urls];
}

void UBTabClient::OnLoadingStateChange(CefRefPtr<CefBrowser> browser,
                                       bool isLoading,
                                       bool canGoBack,
                                       bool canGoForward) {
  if (!IsOwnBrowser(browser)) {
    return;
  }
  tab_.isLoading = isLoading;
  tab_.canGoBack = canGoBack;
  tab_.canGoForward = canGoForward;
  [tab_ stateChanged];
}

bool UBTabClient::OnOpenURLFromTab(CefRefPtr<CefBrowser> browser,
                                   CefRefPtr<CefFrame> frame,
                                   const CefString& target_url,
                                   WindowOpenDisposition target_disposition,
                                   bool user_gesture) {
  // ⌘-click and middle-click on a link arrive here, not in OnBeforePopup. Only the
  // "somewhere else" dispositions become new tabs; anything else navigates this tab.
  switch (target_disposition) {
    case CEF_WOD_NEW_FOREGROUND_TAB:
    case CEF_WOD_NEW_BACKGROUND_TAB:
    case CEF_WOD_NEW_WINDOW:
      return RequestNewTab(browser, target_url, target_disposition, user_gesture);
    default:
      return false;
  }
}

void UBTabClient::OnRenderProcessTerminated(CefRefPtr<CefBrowser> browser,
                                            TerminationStatus status,
                                            int error_code,
                                            const CefString& error_string) {
  if (!IsOwnBrowser(browser)) {
    return;
  }
  NSLog(@"Usun: renderer ended (status %d, code %d): %@", (int)status, error_code,
        ToNSString(error_string));
  [tab_ rendererTerminated];
}
```

- [ ] **Step 7: Build and run the existing smoke test**

Run: `make build 2>&1 | grep -E "error|warning:" | grep -v appintents; make smoke`
Expected:
- no errors or warnings from our files;
- `SMOKE PASS` for both pages, because Plan 1's Swift code still works: `delegate` methods for new tabs are optional, so popups load in the same tab exactly as before.

If `@synthesize url = _url;` causes a "property already synthesized" warning, remove that line. The ivar is then synthesized as `_url` automatically, and `mainFrameURLChanged:` still compiles.

- [ ] **Step 8: Commit**

```bash
git add App/Sources/Engine
git commit -m "feat(engine): graceful close, focus, zoom, favicons, crash and new-tab requests"
```

---

### Task 7: App — tabs in the window and the sidebar

This task replaces the app's Swift layer in one go. The files depend on each other, so the app builds again only at Step 9. Write every file first, then build.

**Files:**
- Rewrite: `App/Sources/TabViewModel.swift`, `App/Sources/SidebarView.swift`, `App/Sources/BrowserWindowController.swift`, `App/Sources/MainMenu.swift`, `App/Sources/AppDelegate.swift`, `App/Sources/SmokeRunner.swift`
- Create: `App/Sources/WindowState.swift`, `App/Sources/Panels.swift`

- [ ] **Step 1: Replace `TabViewModel.swift`**

```swift
import AppKit
import UsunCore

/// One tab in the sidebar. Its Chromium browser (`tab`) is created only when the tab is
/// first shown or opened in the background, so restored tabs cost nothing until clicked.
final class TabViewModel: NSObject, ObservableObject, Identifiable, UBTabDelegate {
    let id: String
    @Published private(set) var record: TabRecord
    @Published private(set) var isLoading = false
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var favicon: NSImage?
    @Published private(set) var isCrashed = false
    private(set) var tab: UBTab?

    /// The record changed (URL, title, name or last use): the window saves.
    var onChange: (() -> Void)?
    /// The browser closed; the tab can no longer show anything.
    var onClosed: ((TabViewModel) -> Void)?
    /// The page asked for a new tab (URL, open in background).
    var onWantsNewTab: ((TabViewModel, URL, Bool) -> Void)?

    init(record: TabRecord) {
        id = record.id
        self.record = record
        super.init()
    }

    var url: String { record.url }
    var displayTitle: String { record.displayTitle }
    var isLoaded: Bool { tab != nil }

    /// Creates the browser if it doesn't exist yet. Returns false if Chromium could not.
    @discardableResult
    func load(in profile: UBProfileContext) -> Bool {
        if let tab { return !tab.isClosed }
        let tab = UBTab(url: record.url.isEmpty ? "about:blank" : record.url, profile: profile)
        tab.delegate = self
        self.tab = tab
        return !tab.isClosed
    }

    /// Marks the tab as used now (the 12-hour archive rule counts from here).
    func touch(_ date: Date) {
        update { $0.lastActive = date }
    }

    func update(_ change: (inout TabRecord) -> Void) {
        var next = record
        change(&next)
        guard next != record else { return }
        record = next
        onChange?()
    }

    // MARK: UBTabDelegate

    func tabDidChangeState(_ tab: UBTab) {
        update { record in
            record.url = tab.url
            // Keep a restored title until the page has its own.
            if !tab.title.isEmpty { record.title = tab.title }
        }
        if isLoading != tab.isLoading { isLoading = tab.isLoading }
        if canGoBack != tab.canGoBack { canGoBack = tab.canGoBack }
        if canGoForward != tab.canGoForward { canGoForward = tab.canGoForward }
        if favicon !== tab.favicon { favicon = tab.favicon }
        if isCrashed != tab.isCrashed { isCrashed = tab.isCrashed }
    }

    func tabDidClose(_ tab: UBTab) {
        onClosed?(self)
    }

    func tab(_ tab: UBTab, wantsNewTabWithURL url: String, background: Bool) {
        guard let target = URL(string: url) else { return }
        onWantsNewTab?(self, target, background)
    }

    func tabRendererDidCrash(_ tab: UBTab) {
        isCrashed = true
    }
}
```

- [ ] **Step 2: Create `WindowState.swift`**

```swift
import AppKit
import Combine
import UsunCore

/// The tabs of one window: their sidebar order (`list`), the live TabViewModels and the
/// selection. The main window (`store` set) saves itself 1 s after each change and
/// archives idle Today tabs; extra windows (⌘N) have no store and are not restored.
final class WindowState: ObservableObject {
    let profileRecord: ProfileRecord
    let profile: UBProfileContext
    let resolver: AddressResolver
    private let store: BrowserStore?
    private let now: () -> Date

    @Published private(set) var list: TabList
    @Published private(set) var selectedID: String?
    /// Incremented to ask the sidebar to focus the address field (⌘T, ⌘L).
    @Published private(set) var addressFocusRequest = 0
    @Published var sidebarVisible = true

    private(set) var models: [String: TabViewModel] = [:]
    private var closedTabs = ClosedTabStack()
    private var initialSelection: String?
    private var selectedSink: AnyCancellable?
    private var saveWork: DispatchWorkItem?
    private var archiveTimer: Timer?
    /// Set once the window is closing or the app is quitting: browsers closing after
    /// that must not change the saved session.
    private(set) var isShuttingDown = false
    /// When each tab last asked for a new tab (one tab per user action, see onWantsNewTab).
    private var lastNewTabRequest: [String: Date] = [:]
    /// A background tab being closed (it was selected first, see closeTab) and the tab
    /// to go back to once it has closed.
    private var closingBackgroundTab: (id: String, returnTo: String)?

    /// A page may ask for at most one new tab in this time (one per user action).
    static let newTabRequestInterval: TimeInterval = 0.5

    /// The selected tab changed (nil: no tabs left); the window shows its view.
    var onSelectionChange: ((TabViewModel?) -> Void)?

    init(
        profileRecord: ProfileRecord,
        profile: UBProfileContext,
        store: BrowserStore?,
        resolver: AddressResolver,
        restoredTabs: [TabRecord] = [],
        selectedID: String? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.profileRecord = profileRecord
        self.profile = profile
        self.store = store
        self.resolver = resolver
        self.now = now
        let list = TabList(restoredTabs)
        self.list = list
        initialSelection = selectedID.flatMap { list.contains(id: $0) ? $0 : nil } ?? list.all.first?.id
        for record in list.all {
            register(TabViewModel(record: record))
        }
    }

    var selected: TabViewModel? { selectedID.flatMap { models[$0] } }
    var canReopenClosedTab: Bool { !closedTabs.isEmpty }
    /// True for the main window, whose tabs are saved and restored.
    var isSaved: Bool { store != nil }

    func model(_ id: String) -> TabViewModel? { models[id] }

    /// Shows the restored selection. Call once the window is ready to display it.
    func showInitialTab() {
        if let id = initialSelection, models[id] != nil {
            select(id)
        } else {
            onSelectionChange?(nil)
        }
        initialSelection = nil
    }

    // MARK: Opening, selecting, closing

    /// Opens a tab (none once the window is shutting down: returns nil).
    @discardableResult
    func newTab(url: URL? = nil, after afterID: String? = nil, select shouldSelect: Bool = true) -> TabViewModel? {
        guard !isShuttingDown else { return nil }
        let date = now()
        let record = TabRecord(
            profileID: profileRecord.id, url: url?.absoluteString ?? "about:blank",
            lastActive: date, created: date
        )
        let model = TabViewModel(record: record)
        register(model)
        list.add(record, after: afterID)
        if shouldSelect {
            select(model.id)
        } else {
            // Loads in the background: its view stays out of the window until selected.
            model.load(in: profile)
        }
        scheduleSave()
        return model
    }

    /// ⌘T: a blank tab with the address field focused.
    func newTabForTyping() {
        guard newTab() != nil else { return }
        focusAddressField()
    }

    /// Focuses the address field, showing the sidebar if it is hidden.
    func focusAddressField() {
        sidebarVisible = true
        addressFocusRequest += 1
    }

    func select(_ id: String) {
        guard let model = models[id] else { return }
        if id == selectedID, model.isLoaded { return }
        if let previous = selected, previous.id != id {
            previous.touch(now())
        }
        if let closing = closingBackgroundTab, closing.id != id {
            closingBackgroundTab = nil  // the user moved on
        }
        selectedID = id
        if !model.load(in: profile) {
            NSLog("Usun: could not create a browser for %@", model.url)
        }
        model.touch(now())
        // Re-render whoever observes the window when the selected tab changes.
        selectedSink = model.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        onSelectionChange?(model)
        scheduleSave()
    }

    /// ⌘W, the × button, middle-click: asks the page first. The tab leaves the sidebar
    /// once its browser has closed. Tabs that never loaded go at once.
    /// A loaded background tab is selected first (as Chrome does), so a "Leave site?"
    /// dialog appears over it; once it has closed, the previous tab is selected again.
    func closeTab(_ id: String) {
        guard let model = models[id] else { return }
        guard let tab = model.tab, !tab.isClosed else {
            remove(model)
            return
        }
        if let previous = selectedID, previous != id {
            select(id)
            closingBackgroundTab = (id: id, returnTo: previous)
        }
        tab.requestClose()
    }

    /// ⌘⇧T
    func reopenClosedTab() {
        guard !isShuttingDown, var record = closedTabs.pop() else { return }
        record.id = TabRecord.newID()
        record.lastActive = now()
        let model = TabViewModel(record: record)
        register(model)
        list.add(record)
        select(model.id)
        scheduleSave()
    }

    func selectTab(number: Int) {
        if let tab = list.tab(forShortcut: number) { select(tab.id) }
    }

    func selectNeighbor(offset: Int) {
        guard let id = selectedID, let tab = list.neighbor(of: id, offset: offset) else { return }
        select(tab.id)
    }

    // MARK: Editing

    /// Pin goes to the end of Pinned; unpin goes to the top of Today.
    func togglePin(_ id: String) {
        guard let tab = list.tab(id: id) else { return }
        if tab.section == .pinned {
            list.move(id: id, to: .today, index: 0)
        } else {
            list.move(id: id, to: .pinned, index: list.pinned.count)
        }
        scheduleSave()
    }

    /// Drag and drop onto a tab: puts the tab just before the target (in its section).
    /// Dropping a tab onto the tab right below it changes nothing.
    func moveTab(_ id: String, before targetID: String) {
        guard id != targetID, let source = list.tab(id: id), let target = list.tab(id: targetID) else { return }
        let sameSectionAbove = source.section == target.section && source.position < target.position
        list.move(id: id, to: target.section, index: sameSectionAbove ? target.position - 1 : target.position)
        scheduleSave()
    }

    /// Drag and drop below the last tab of a section.
    func moveTab(_ id: String, toEndOf section: TabSection) {
        guard let source = list.tab(id: id) else { return }
        let count = section == .pinned ? list.pinned.count : list.today.count
        list.move(id: id, to: section, index: source.section == section ? count - 1 : count)
        scheduleSave()
    }

    /// Gives the tab a name; an empty name goes back to the page title.
    func rename(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        models[id]?.update { $0.customTitle = trimmed.isEmpty ? nil : trimmed }
    }

    // MARK: Saving and archiving

    /// Writes the tabs and selection now (on quit, on window close, or 1 s after a change).
    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        guard let store, !isShuttingDown else { return }
        do {
            try store.replaceOpenTabs(profileID: profileRecord.id, with: list.all)
            try store.setSetting(SettingKey.selectedTab(profileID: profileRecord.id), to: selectedID)
        } catch {
            NSLog("Usun: could not save tabs: %@", "\(error)")
        }
    }

    /// Saves, then freezes the session: the window is closing or the app is quitting,
    /// and the browsers closing now must not empty the saved tabs.
    func shutDown() {
        saveNow()
        isShuttingDown = true
        archiveTimer?.invalidate()
        archiveTimer = nil
    }

    /// Archives idle Today tabs now and every 10 minutes (main window only).
    func startArchiving() {
        guard store != nil else { return }
        archiveIdleTabs()
        archiveTimer = Timer.scheduledTimer(withTimeInterval: 10 * 60, repeats: true) { [weak self] _ in
            self?.archiveIdleTabs()
        }
    }

    /// Archives the idle Today tabs (`TabArchiver`). The store saves the archive and the
    /// remaining open tabs in one transaction; only if that succeeds do the tabs leave the
    /// sidebar and their browsers get force-closed. If it fails, it logs and changes
    /// nothing, and the next run (10 minutes later) tries again.
    func archiveIdleTabs() {
        guard let store, !isShuttingDown else { return }
        let ids = TabArchiver.idsToArchive(in: list, selectedID: selectedID, now: now())
        guard !ids.isEmpty else { return }
        var remainingList = list
        let records = ids.compactMap { remainingList.remove(id: $0) }
        do {
            try store.archive(records, keepingOpen: remainingList.all, profileID: profileRecord.id)
        } catch {
            NSLog("Usun: could not archive idle tabs: %@", "\(error)")
            return
        }
        list = remainingList
        for record in records {
            if let model = models.removeValue(forKey: record.id) {
                model.onClosed = nil
                model.tab?.close()
            }
        }
    }

    // MARK: Private

    private func register(_ model: TabViewModel) {
        models[model.id] = model
        model.onChange = { [weak self, weak model] in
            guard let self, let model else { return }
            self.list.update(id: model.id) { $0 = model.record }
            self.scheduleSave()
        }
        model.onClosed = { [weak self] model in
            self?.browserDidClose(model)
        }
        model.onWantsNewTab = { [weak self] model, url, background in
            self?.openRequestedTab(url: url, from: model, background: background)
        }
    }

    /// A page asked for a new tab: next to it (top of Today for a pinned tab). At most
    /// one per `newTabRequestInterval` per tab, so one click never opens several tabs.
    private func openRequestedTab(url: URL, from opener: TabViewModel, background: Bool) {
        guard !isShuttingDown, models[opener.id] != nil else { return }
        let date = now()
        if let last = lastNewTabRequest[opener.id],
           date.timeIntervalSince(last) < Self.newTabRequestInterval, date >= last {
            NSLog("Usun: ignored a second new-tab request from one tab: %@", url.absoluteString)
            return
        }
        lastNewTabRequest[opener.id] = date
        newTab(url: url, after: opener.id, select: !background)
    }

    private func browserDidClose(_ model: TabViewModel) {
        guard !isShuttingDown, !UBEngine.isQuitting else { return }
        remove(model)
    }

    private func remove(_ model: TabViewModel) {
        guard models[model.id] != nil else { return }
        let wasSelected = selectedID == model.id
        var next = wasSelected ? list.selectionAfterRemoving(id: model.id) : nil
        if let closing = closingBackgroundTab, closing.id == model.id {
            closingBackgroundTab = nil
            if wasSelected, models[closing.returnTo] != nil { next = closing.returnTo }
        }
        list.remove(id: model.id)
        closedTabs.push(model.record)
        models[model.id] = nil
        lastNewTabRequest[model.id] = nil
        if wasSelected {
            selectedID = nil
            selectedSink = nil
            // Usually called from CEF's close callback (OnBeforeClose): select the next
            // tab, which may create a browser, on the next run-loop turn instead.
            DispatchQueue.main.async { [weak self] in
                self?.selectAfterRemoval(next)
            }
        }
        scheduleSave()
    }

    /// Selects `next` unless the window changed meanwhile: something else got selected,
    /// the window is closing, or `next` is gone too (then the first tab, if any).
    private func selectAfterRemoval(_ next: String?) {
        guard selectedID == nil, !isShuttingDown else { return }
        if let id = next.flatMap({ models[$0] != nil ? $0 : nil }) ?? list.all.first?.id {
            select(id)
        } else {
            onSelectionChange?(nil)
        }
    }

    private func scheduleSave() {
        guard store != nil, !isShuttingDown else { return }
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }
}
```

- [ ] **Step 3: Create `Panels.swift`**

```swift
import SwiftUI

/// A small filled button in the profile color, like Usun Terminal's chips.
struct UsunButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(Theme.background)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(Theme.defaultAccent.opacity(configuration.isPressed ? 0.7 : 1))
            )
    }
}

/// Shown when a window has no tabs (like Usun Terminal's empty profile).
struct EmptyTabsPanel: View {
    let onNewTab: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text("No tabs open")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Theme.foreground)
            Button("New Tab", action: onNewTab)
                .buttonStyle(UsunButtonStyle())
            Text("or press ⌘T")
                .font(.system(size: 12))
                .foregroundColor(Theme.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}

/// Shown over a tab whose page crashed (spec §9).
struct CrashedTabPanel: View {
    let onReload: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 30))
                .foregroundColor(Theme.muted)
            Text("This page crashed")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Theme.foreground)
            Text("Its process stopped unexpectedly. Other tabs are not affected.")
                .font(.system(size: 12))
                .foregroundColor(Theme.muted)
            Button("Reload", action: onReload)
                .buttonStyle(UsunButtonStyle())
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}
```

- [ ] **Step 4: Replace `SidebarView.swift`**

```swift
import SwiftUI
import UniformTypeIdentifiers
import UsunCore

/// The sidebar: navigation, the address field, Pinned and Today tabs, New Tab.
struct SidebarView: View {
    @ObservedObject var state: WindowState

    @State private var address = ""
    @FocusState private var addressFocused: Bool
    @State private var renamingID: String?

    private var selected: TabViewModel? { state.selected }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Shares the top row with the window's traffic lights (they sit on the left).
            HStack(spacing: 2) {
                Spacer()
                NavButton(symbol: "chevron.left", help: "Back (⌘[)", enabled: selected?.canGoBack ?? false) {
                    selected?.tab?.goBack()
                }
                NavButton(symbol: "chevron.right", help: "Forward (⌘])", enabled: selected?.canGoForward ?? false) {
                    selected?.tab?.goForward()
                }
                NavButton(
                    symbol: (selected?.isLoading ?? false) ? "xmark" : "arrow.clockwise",
                    help: (selected?.isLoading ?? false) ? "Stop" : "Reload (⌘R)",
                    enabled: selected?.isLoaded ?? false
                ) {
                    if selected?.isLoading ?? false {
                        selected?.tab?.stopLoading()
                    } else {
                        selected?.tab?.reload()
                    }
                }
            }
            .frame(height: 30)

            TextField("Search or enter address", text: $address)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundColor(Theme.foreground)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.white.opacity(addressFocused ? 0.10 : 0.06))
                )
                .focused($addressFocused)
                .onSubmit(submitAddress)
                .onExitCommand {
                    syncAddress()
                    addressFocused = false
                }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 2) {
                    ForEach(state.list.pinned) { record in
                        row(record)
                    }
                    PinDivider()
                        .onDrop(of: [.text], delegate: TabDropDelegate(state: state, target: nil, section: .pinned))
                    ForEach(state.list.today) { record in
                        row(record)
                    }
                    NewTabRow { state.newTabForTyping() }
                        .onDrop(of: [.text], delegate: TabDropDelegate(state: state, target: nil, section: .today))
                }
            }
        }
        .padding(.top, 6)
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            syncAddress()
            if state.addressFocusRequest > 0 { addressFocused = true }
        }
        .onChange(of: state.selectedID) { syncAddress() }
        .onChange(of: selected?.url) {
            if !addressFocused { syncAddress() }
        }
        .onChange(of: addressFocused) {
            if !addressFocused { syncAddress() }
        }
        .onChange(of: state.addressFocusRequest) { addressFocused = true }
    }

    @ViewBuilder
    private func row(_ record: TabRecord) -> some View {
        if let model = state.model(record.id) {
            TabRowView(
                model: model,
                isSelected: state.selectedID == record.id,
                isRenaming: renamingID == record.id,
                isPinned: record.section == .pinned,
                onSelect: { state.select(record.id) },
                onClose: { state.closeTab(record.id) },
                onTogglePin: { state.togglePin(record.id) },
                onStartRename: { renamingID = record.id },
                onFinishRename: { name in
                    if let name { state.rename(record.id, to: name) }
                    renamingID = nil
                }
            )
            .onDrop(of: [.text], delegate: TabDropDelegate(state: state, target: record.id, section: record.section))
        }
    }

    /// Shows the selected tab's address (blank for a new tab, so the placeholder shows).
    private func syncAddress() {
        let url = selected?.url ?? ""
        address = url == "about:blank" ? "" : url
    }

    private func submitAddress() {
        guard let url = state.resolver.resolve(address) else { return }
        if let tab = selected?.tab, !tab.isClosed {
            tab.loadURL(url.absoluteString)
        } else {
            state.newTab(url: url)
        }
        addressFocused = false
        // After SwiftUI has let go of the text field, hand the keyboard to the page.
        DispatchQueue.main.async { state.selected?.tab?.focusPage() }
    }
}

private struct NavButton: View {
    let symbol: String
    let help: String
    let enabled: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 24)
                .foregroundColor(enabled ? Theme.foreground : Theme.dim)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.white.opacity(hovering && enabled ? 0.08 : 0))
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
        .onHover { hovering = $0 }
    }
}

private struct TabRowView: View {
    @ObservedObject var model: TabViewModel
    let isSelected: Bool
    let isRenaming: Bool
    let isPinned: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    let onTogglePin: () -> Void
    let onStartRename: () -> Void
    /// The new name, or nil when renaming was cancelled.
    let onFinishRename: (String?) -> Void

    @State private var hovering = false
    @State private var draft = ""
    @State private var renameFinished = false
    @FocusState private var draftFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TabIcon(model: model)
                .frame(width: 16, height: 16)

            if isRenaming {
                TextField("Tab name", text: $draft)
                    .textFieldStyle(.plain)
                    .foregroundColor(Theme.foreground)
                    .focused($draftFocused)
                    .onSubmit { finishRename(draft) }
                    .onExitCommand { finishRename(nil) }
                    // Clicking elsewhere keeps the new name, as in Finder.
                    .onChange(of: draftFocused) {
                        if !draftFocused { finishRename(draft) }
                    }
                    .onAppear {
                        draft = model.displayTitle
                        renameFinished = false
                        draftFocused = true
                    }
            } else {
                Text(model.displayTitle)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundColor(Theme.foreground)
            }

            Spacer(minLength: 0)

            if hovering && !isRenaming {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .foregroundColor(Theme.muted)
                .help("Close Tab (⌘W)")
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(isSelected ? 0.12 : (hovering ? 0.05 : 0)))
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onSelect)
        .simultaneousGesture(TapGesture(count: 2).onEnded(onStartRename))
        .overlay(MiddleClickCatcher(action: onClose))
        .contextMenu {
            Button(isPinned ? "Unpin Tab" : "Pin Tab", action: onTogglePin)
            Button("Rename…", action: onStartRename)
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(model.url, forType: .string)
            }
            Divider()
            Button("Close Tab", action: onClose)
        }
        .onDrag { NSItemProvider(object: model.id as NSString) }
    }

    /// Ends renaming once: Enter, Esc (nil) or losing focus, whichever comes first.
    private func finishRename(_ name: String?) {
        guard isRenaming, !renameFinished else { return }
        renameFinished = true
        onFinishRename(name)
    }
}

private struct TabIcon: View {
    @ObservedObject var model: TabViewModel

    var body: some View {
        Group {
            if model.isLoading {
                ProgressView().controlSize(.small).scaleEffect(0.6)
            } else if model.isCrashed {
                Image(systemName: "exclamationmark.triangle")
            } else if let favicon = model.favicon {
                Image(nsImage: favicon).resizable().interpolation(.high)
            } else {
                Image(systemName: "globe")
            }
        }
        .foregroundColor(Theme.muted)
    }
}

/// The line between Pinned and Today; dropping a tab on it pins the tab.
private struct PinDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.border)
            .frame(height: 1)
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
            .help("Drop a tab here to pin it")
    }
}

private struct NewTabRow: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .frame(width: 16, height: 16)
                Text("New Tab")
                Spacer(minLength: 0)
            }
            .font(.system(size: 13))
            .foregroundColor(Theme.muted)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(hovering ? 0.05 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("New Tab (⌘T)")
        .onHover { hovering = $0 }
    }
}

/// Drops a dragged tab (its id as text) before `target`, or at the end of `section`.
private struct TabDropDelegate: DropDelegate {
    let state: WindowState
    let target: String?
    // Qualified: SwiftUI (macOS 15) has its own TabSection.
    let section: UsunCore.TabSection

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let provider = info.itemProviders(for: [.text]).first,
              provider.canLoadObject(ofClass: NSString.self)
        else { return false }
        provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let id = (object as? NSString).map(String.init) else { return }
            DispatchQueue.main.async {
                if let target {
                    state.moveTab(id, before: target)
                } else {
                    state.moveTab(id, toEndOf: section)
                }
            }
        }
        return true
    }
}

/// Middle-click on a row closes the tab. SwiftUI has no middle-click gesture, so this
/// view takes part in hit-testing only for "other mouse" events and lets clicks through.
private struct MiddleClickCatcher: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView() }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.action = action
    }

    final class CatcherView: NSView {
        var action: (() -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            switch NSApp.currentEvent?.type {
            case .otherMouseDown, .otherMouseUp: return super.hitTest(point)
            default: return nil
            }
        }

        override func otherMouseDown(with event: NSEvent) {}

        override func otherMouseUp(with event: NSEvent) {
            if event.buttonNumber == 2 { action?() }
        }
    }
}
```

- [ ] **Step 5: Replace `BrowserWindowController.swift`**

```swift
import AppKit
import Combine
import SwiftUI
import UsunCore

/// One browser window: tinted frame, the sidebar on the left and the selected tab's web
/// view inset on the right (or the "no tabs" / "page crashed" panels).
final class BrowserWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    let state: WindowState
    var onClose: (() -> Void)?

    private static let autosaveName = "UsunBrowserWindow"
    private let webContainer = NSView()
    private let emptyPanel: NSHostingView<EmptyTabsPanel>
    private let crashPanel: NSHostingView<CrashedTabPanel>
    private var sidebarWidth: NSLayoutConstraint?
    private var webLeading: NSLayoutConstraint?
    private var crashSink: AnyCancellable?
    private var titleSink: AnyCancellable?
    private var sidebarSink: AnyCancellable?

    init(state: WindowState) {
        self.state = state
        emptyPanel = NSHostingView(rootView: EmptyTabsPanel { [weak state] in state?.newTabForTyping() })
        crashPanel = NSHostingView(rootView: CrashedTabPanel { [weak state] in state?.selected?.tab?.reload() })

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Usun Browser"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Theme.nsBackground
        window.appearance = NSAppearance(named: .darkAqua)
        window.minSize = NSSize(width: 640, height: 400)
        window.isReleasedWhenClosed = false

        super.init(window: window)
        window.delegate = self
        window.contentView = makeContent()

        if state.isSaved {
            // The main window remembers its size and place.
            window.setFrameAutosaveName(Self.autosaveName)
            if !window.setFrameUsingName(Self.autosaveName) { window.center() }
        } else if let key = NSApp.keyWindow {
            // Extra windows cascade from the current one.
            window.setFrameTopLeftPoint(NSPoint(x: key.frame.minX + 24, y: key.frame.maxY - 24))
        } else {
            window.center()
        }

        state.onSelectionChange = { [weak self] model in self?.show(model) }
        sidebarSink = state.$sidebarVisible.dropFirst().sink { [weak self] visible in
            self?.setSidebar(visible: visible)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    private func makeContent() -> NSView {
        let root = NSView()
        let background = NSHostingView(rootView: ProfileBackground(accent: Theme.defaultAccent))
        let sidebar = NSHostingView(rootView: SidebarView(state: state))
        sidebar.sizingOptions = []  // the width constraint decides (0 when hidden)
        sidebar.wantsLayer = true
        sidebar.layer?.masksToBounds = true

        webContainer.wantsLayer = true
        webContainer.layer?.cornerRadius = 8
        webContainer.layer?.masksToBounds = true

        for view in [background, sidebar, webContainer] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        for panel in [emptyPanel as NSView, crashPanel] {
            panel.translatesAutoresizingMaskIntoConstraints = false
            panel.isHidden = true
            webContainer.addSubview(panel)
            NSLayoutConstraint.activate([
                panel.leadingAnchor.constraint(equalTo: webContainer.leadingAnchor),
                panel.trailingAnchor.constraint(equalTo: webContainer.trailingAnchor),
                panel.topAnchor.constraint(equalTo: webContainer.topAnchor),
                panel.bottomAnchor.constraint(equalTo: webContainer.bottomAnchor),
            ])
        }

        let inset = Theme.contentInset
        let width = sidebar.widthAnchor.constraint(equalToConstant: Theme.sidebarWidth)
        let leading = webContainer.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor)
        sidebarWidth = width
        webLeading = leading
        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            background.topAnchor.constraint(equalTo: root.topAnchor),
            background.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            width,

            leading,
            webContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -inset),
            webContainer.topAnchor.constraint(equalTo: root.topAnchor, constant: inset),
            webContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -inset),
        ])
        return root
    }

    /// Puts the selected tab's view in the content area (below the panels).
    private func show(_ model: TabViewModel?) {
        for view in webContainer.subviews where view !== emptyPanel && view !== crashPanel {
            view.removeFromSuperview()
        }
        if let view = model?.tab?.view {
            view.frame = webContainer.bounds
            view.autoresizingMask = [.width, .height]
            webContainer.addSubview(view, positioned: .below, relativeTo: emptyPanel)
        }
        emptyPanel.isHidden = model != nil
        crashPanel.isHidden = true
        crashSink = model?.$isCrashed.sink { [weak self] crashed in
            self?.crashPanel.isHidden = !crashed
        }
        // The window title (Window menu, Mission Control) follows the tab's title.
        window?.title = "Usun Browser"
        titleSink = model?.$record.map(\.displayTitle).removeDuplicates().sink { [weak self] title in
            self?.window?.title = title.isEmpty ? "Usun Browser" : title
        }
    }

    private func setSidebar(visible: Bool) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            sidebarWidth?.animator().constant = visible ? Theme.sidebarWidth : 0
            webLeading?.animator().constant = visible ? 0 : Theme.contentInset
        }
    }

    // MARK: Menu actions (reached through the responder chain)

    @objc func usunNewTab(_ sender: Any?) { state.newTabForTyping() }
    @objc func usunOpenLocation(_ sender: Any?) { state.focusAddressField() }
    @objc func usunReopenClosedTab(_ sender: Any?) { state.reopenClosedTab() }
    @objc func usunNextTab(_ sender: Any?) { state.selectNeighbor(offset: 1) }
    @objc func usunPreviousTab(_ sender: Any?) { state.selectNeighbor(offset: -1) }
    @objc func usunToggleSidebar(_ sender: Any?) { state.sidebarVisible.toggle() }
    @objc func usunGoBack(_ sender: Any?) { state.selected?.tab?.goBack() }
    @objc func usunGoForward(_ sender: Any?) { state.selected?.tab?.goForward() }
    @objc func usunReload(_ sender: Any?) { state.selected?.tab?.reload() }
    @objc func usunZoomIn(_ sender: Any?) { state.selected?.tab?.zoom(.zoomIn) }
    @objc func usunZoomOut(_ sender: Any?) { state.selected?.tab?.zoom(.zoomOut) }
    @objc func usunResetZoom(_ sender: Any?) { state.selected?.tab?.zoom(.resetZoom) }

    @objc func usunSelectTabNumber(_ sender: NSMenuItem) {
        state.selectTab(number: sender.tag)
    }

    /// ⌘W closes the selected tab; with no tabs left it closes the window.
    @objc func usunCloseTab(_ sender: Any?) {
        if let id = state.selectedID {
            state.closeTab(id)
        } else {
            window?.performClose(sender)
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let tab = state.selected
        switch item.action {
        case #selector(usunGoBack(_:)):
            return tab?.canGoBack ?? false
        case #selector(usunGoForward(_:)):
            return tab?.canGoForward ?? false
        case #selector(usunReload(_:)):
            return tab?.isLoaded ?? false
        case #selector(usunZoomIn(_:)):
            return tab?.tab?.canZoom(.zoomIn) ?? false
        case #selector(usunZoomOut(_:)):
            return tab?.tab?.canZoom(.zoomOut) ?? false
        case #selector(usunResetZoom(_:)):
            return tab?.tab?.canZoom(.resetZoom) ?? false
        case #selector(usunReopenClosedTab(_:)):
            return state.canReopenClosedTab
        case #selector(usunNextTab(_:)), #selector(usunPreviousTab(_:)):
            return state.list.all.count > 1
        case #selector(usunSelectTabNumber(_:)):
            return state.list.tab(forShortcut: item.tag) != nil
        case #selector(usunToggleSidebar(_:)):
            item.title = state.sidebarVisible ? "Hide Sidebar" : "Show Sidebar"
            return true
        default:
            return true
        }
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        // Save first: the browsers closing below must not change the saved tabs.
        state.shutDown()
        for model in state.models.values {
            model.tab?.close()
        }
        // Let AppKit finish closing before the owner drops this controller.
        DispatchQueue.main.async { [weak self] in
            self?.onClose?()
        }
    }
}
```

- [ ] **Step 6: Replace `MainMenu.swift`**

```swift
import AppKit

/// The menu bar. Shortcuts follow Usun Terminal where they overlap (⌘T, ⌘W, ⌘1–9,
/// ⌘⇧[ / ⌘⇧], ⌃Tab) and browser conventions elsewhere (⌘L, ⌘[ / ⌘], ⌘⇧T).
enum MainMenu {
    static func make() -> NSMenu {
        let main = NSMenu()

        let app = submenu(in: main, title: "Usun Browser")
        app.addItem(item("About Usun Browser", #selector(AppDelegate.showAbout(_:)), ""))
        app.addItem(.separator())
        app.addItem(item("Hide Usun Browser", #selector(NSApplication.hide(_:)), "h"))
        app.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        app.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:)), ""))
        app.addItem(.separator())
        app.addItem(item("Quit Usun Browser", #selector(NSApplication.terminate(_:)), "q"))

        let file = submenu(in: main, title: "File")
        file.addItem(item("New Tab", #selector(BrowserWindowController.usunNewTab(_:)), "t"))
        file.addItem(item("New Window", #selector(AppDelegate.usunNewWindow(_:)), "n"))
        file.addItem(item("Reopen Closed Tab", #selector(BrowserWindowController.usunReopenClosedTab(_:)), "t", [.command, .shift]))
        file.addItem(item("Open Location…", #selector(BrowserWindowController.usunOpenLocation(_:)), "l"))
        file.addItem(.separator())
        file.addItem(item("Close Tab", #selector(BrowserWindowController.usunCloseTab(_:)), "w"))
        file.addItem(item("Close Window", #selector(NSWindow.performClose(_:)), "w", [.command, .shift]))

        let edit = submenu(in: main, title: "Edit")
        edit.addItem(item("Undo", Selector(("undo:")), "z"))
        edit.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
        edit.addItem(.separator())
        edit.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        edit.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        edit.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        edit.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))

        let view = submenu(in: main, title: "View")
        view.addItem(item("Hide Sidebar", #selector(BrowserWindowController.usunToggleSidebar(_:)), "s"))
        view.addItem(.separator())
        view.addItem(item("Reload Page", #selector(BrowserWindowController.usunReload(_:)), "r"))
        view.addItem(item("Back", #selector(BrowserWindowController.usunGoBack(_:)), "["))
        view.addItem(item("Forward", #selector(BrowserWindowController.usunGoForward(_:)), "]"))
        view.addItem(.separator())
        view.addItem(item("Zoom In", #selector(BrowserWindowController.usunZoomIn(_:)), "="))
        // ⌘+ as well (⇧= on most keyboards), as in other browsers.
        view.addItem(hidden(item("Zoom In", #selector(BrowserWindowController.usunZoomIn(_:)), "+")))
        view.addItem(item("Zoom Out", #selector(BrowserWindowController.usunZoomOut(_:)), "-"))
        view.addItem(item("Actual Size", #selector(BrowserWindowController.usunResetZoom(_:)), "0"))

        let tab = submenu(in: main, title: "Tab")
        tab.addItem(item("Select Next Tab", #selector(BrowserWindowController.usunNextTab(_:)), "}"))
        tab.addItem(item("Select Previous Tab", #selector(BrowserWindowController.usunPreviousTab(_:)), "{"))
        tab.addItem(hidden(item("Select Next Tab", #selector(BrowserWindowController.usunNextTab(_:)), "\t", [.control])))
        tab.addItem(hidden(item("Select Previous Tab", #selector(BrowserWindowController.usunPreviousTab(_:)), "\t", [.control, .shift])))
        for number in 1...9 {
            let select = item("Select Tab \(number)", #selector(BrowserWindowController.usunSelectTabNumber(_:)), "\(number)")
            select.tag = number
            tab.addItem(hidden(select))
        }

        let window = submenu(in: main, title: "Window")
        window.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        NSApp.windowsMenu = window

        return main
    }

    private static func item(
        _ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = [.command]
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    /// A shortcut that works but doesn't clutter the menu.
    private static func hidden(_ item: NSMenuItem) -> NSMenuItem {
        item.isHidden = true
        item.allowsKeyEquivalentWhenHidden = true
        return item
    }

    private static func submenu(in main: NSMenu, title: String) -> NSMenu {
        let item = NSMenuItem()
        let menu = NSMenu(title: title)
        item.submenu = menu
        main.addItem(item)
        return menu
    }
}
```

- [ ] **Step 7: Replace `AppDelegate.swift`**

```swift
import AppKit
import UsunCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let paths: AppPaths
    private let resolver = AddressResolver(searchEngine: .google)
    private var store: BrowserStore?
    private var profileRecord: ProfileRecord?
    private var profile: UBProfileContext?
    private var windowControllers: [BrowserWindowController] = []
    private var smokeRunner: SmokeRunner?

    // The first window opens once both have happened, in either order.
    private var didFinishLaunching = false
    private var engineIsReady = false
    private var didOpenFirstWindow = false

    init(paths: AppPaths) {
        self.paths = paths
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make()
        didFinishLaunching = true
        openFirstWindowIfReady()
    }

    /// "About Usun Browser" menu item (reached through the responder chain).
    @objc func showAbout(_ sender: Any?) {
        AboutWindowController.shared.show()
    }

    /// Called by UBEngine once CEF's context is ready; only now may tabs be created.
    func engineDidBecomeReady() {
        engineIsReady = true
        openFirstWindowIfReady()
    }

    private func openFirstWindowIfReady() {
        guard didFinishLaunching, engineIsReady, !didOpenFirstWindow else { return }
        didOpenFirstWindow = true
        // Quit was requested before the engine was ready: never create a tab now.
        guard !UBEngine.isQuitting else { return }

        let opened: (store: BrowserStore, backup: URL?)
        let record: ProfileRecord
        do {
            opened = try BrowserStore.open(at: paths.database)
            record = try opened.store.profilesCreatingDefault()[0]
        } catch BrowserStoreError.newerVersion {
            showFatalAlert(
                "Your data was made by a newer version of Usun Browser",
                detail: "This version can't read it and has left it untouched. Install the newer version "
                    + "of Usun Browser to open it.\n\(paths.database.path)"
            )
            return
        } catch {
            showFatalAlert("Usun Browser could not open its data", detail: "\(paths.database.path)\n\(error)")
            return
        }
        store = opened.store
        profileRecord = record

        // Plan 2B switches between several profiles; for now the first one.
        guard let profile = UBProfileContext(cachePath: paths.profileDirectory(id: record.id).path) else {
            // Never fall back to an in-memory profile: the user would lose everything they do.
            showFatalAlert(
                "Usun Browser could not open your profile",
                detail: "The profile folder could not be opened:\n\(paths.profileDirectory(id: record.id).path)"
            )
            return
        }
        self.profile = profile

        let smoke = SmokeConfig(environment: ProcessInfo.processInfo.environment)
        let startURL = smoke?.scenario == .sessionCheck ? nil : smoke?.url
        guard let controller = openMainWindow(startURL: startURL) else { return }
        NSApp.activate(ignoringOtherApps: true)

        if let backup = opened.backup {
            showWarning(
                "Your saved tabs could not be read",
                detail: "They were reset. The damaged file was kept as \(backup.lastPathComponent)\n"
                    + "in \(backup.deletingLastPathComponent().path)."
            )
        }
        if let smoke {
            let runner = SmokeRunner(config: smoke, state: controller.state, window: controller.window)
            smokeRunner = runner
            runner.start()
        }
    }

    /// Opens the window whose tabs are saved and restored. `startURL` opens as a new tab
    /// (smoke tests); otherwise an empty session gets one blank tab ready for typing.
    /// If the saved tabs can't be read, the window opens without saving (so the session
    /// is never overwritten) and says so.
    @discardableResult
    private func openMainWindow(startURL: URL? = nil) -> BrowserWindowController? {
        guard let store, let profileRecord, let profile else { return nil }
        let restored: [TabRecord]
        var windowStore: BrowserStore? = store
        do {
            restored = try store.openTabs(profileID: profileRecord.id)
        } catch {
            NSLog("Usun: could not read the saved tabs: %@", "\(error)")
            restored = []
            windowStore = nil
            showWarning(
                "Your saved tabs could not be read; they are left untouched",
                detail: "Tabs you open in this window won't be saved.\n\(error)"
            )
        }
        // Only a preference: a failed read just selects the first tab.
        let selected = windowStore == nil
            ? nil : (try? store.setting(SettingKey.selectedTab(profileID: profileRecord.id))) ?? nil
        let state = WindowState(
            profileRecord: profileRecord, profile: profile, store: windowStore, resolver: resolver,
            restoredTabs: restored, selectedID: selected
        )
        let controller = show(state)
        state.showInitialTab()
        if let startURL {
            state.newTab(url: startURL)
        } else if state.list.isEmpty {
            state.newTabForTyping()
        }
        if let tab = state.selected?.tab, tab.isClosed {
            // CEF could not create the browser: the window would stay blank forever.
            showFatalAlert(
                "Usun Browser could not open a browser tab",
                detail: "Chromium could not create a browser. See the log for details:\n\(paths.cefLog.path)"
            )
            return nil
        }
        state.startArchiving()
        return controller
    }

    @discardableResult
    private func show(_ state: WindowState) -> BrowserWindowController {
        let controller = BrowserWindowController(state: state)
        controller.onClose = { [weak self, weak controller] in
            self?.windowControllers.removeAll { $0 === controller }
        }
        windowControllers.append(controller)
        controller.showWindow(nil)
        return controller
    }

    /// ⌘N: brings back the main window (with its saved tabs) if it was closed; otherwise
    /// opens an extra window with one new tab. Extra windows are not saved.
    @objc func usunNewWindow(_ sender: Any?) {
        guard let profileRecord, let profile, !UBEngine.isQuitting else { return }
        if !windowControllers.contains(where: { $0.state.isSaved }) {
            openMainWindow()
            return
        }
        let state = WindowState(profileRecord: profileRecord, profile: profile, store: nil, resolver: resolver)
        show(state)
        state.showInitialTab()
        state.newTabForTyping()
    }

    /// Another launch with the same data folder was handed to this instance: come forward.
    func bringToFront() {
        NSApp.activate(ignoringOtherApps: true)
        windowControllers.first?.window?.makeKeyAndOrderFront(nil)
    }

    /// Asked by UBApplication before quitting: save every window's tabs now, before
    /// UBEngine closes the browsers (closing must not change the saved session).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for controller in windowControllers {
            controller.state.shutDown()
        }
        return .terminateNow
    }

    /// Called by main.swift after the message loop ends and before CEF shuts down:
    /// everything that holds a browser or request context must be gone by then.
    func tearDown() {
        smokeRunner = nil
        for controller in windowControllers {
            controller.onClose = nil
            controller.close()
        }
        windowControllers.removeAll()
        profile = nil
        store = nil
    }

    /// Shows a critical alert, then quits.
    private func showFatalAlert(_ message: String, detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: "Quit")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        NSApp.terminate(nil)
    }

    private func showWarning(_ message: String, detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
```

- [ ] **Step 8: Replace `SmokeRunner.swift`**

```swift
import AppKit
import Combine
import UsunCore

/// Runs one smoke scenario (see SmokeConfig.Scenario), writes the result, then quits.
final class SmokeRunner {
    static let firstPageTitle = "Usun Smoke OK"
    static let secondPageName = "tab-two.html"

    private let config: SmokeConfig
    private let state: WindowState
    private weak var window: NSWindow?
    private let started = Date()
    private var cancellable: AnyCancellable?
    private var finished = false
    private var openedSecondTab = false

    init(config: SmokeConfig, state: WindowState, window: NSWindow?) {
        self.config = config
        self.state = state
        self.window = window
    }

    func start() {
        if config.scenario == .sessionCheck, let problem = restoredSessionProblem() {
            NSLog("Usun smoke: %@", problem)
            finish(ok: false)
            return
        }
        // Check after every change, on the next run-loop turn (objectWillChange fires before it).
        cancellable = state.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.check() }
        }
        DispatchQueue.main.async { [weak self] in self?.check() }
        DispatchQueue.main.asyncAfter(deadline: .now() + config.timeout) { [weak self] in
            self?.finish(ok: false)
        }
    }

    private func check() {
        guard !finished, let selected = state.selected else { return }
        // The live page title, not the record: a restored record already has the saved
        // title, and session-check must see the page really load.
        let title = selected.tab?.title ?? ""
        switch config.scenario {
        case .page, .sessionCheck:
            if title == config.expectedTitle { finish(ok: true) }
        case .sessionWrite:
            if !openedSecondTab, title == Self.firstPageTitle {
                openedSecondTab = true
                let second = config.url.deletingLastPathComponent().appendingPathComponent(Self.secondPageName)
                state.newTab(url: second)
            } else if openedSecondTab, title == config.expectedTitle {
                finish(ok: true)
            }
        }
    }

    /// session-check: the previous run's two tabs must be back in order, the second one
    /// selected, and the first one not loaded (restored tabs load only when shown).
    private func restoredSessionProblem() -> String? {
        let tabs = state.list.all
        let urls = tabs.map(\.url)
        guard tabs.count == 2, urls[0].hasSuffix("/smoke.html"), urls[1].hasSuffix("/" + Self.secondPageName) else {
            return "restored tabs are \(urls)"
        }
        guard state.selectedID == tabs[1].id else {
            return "the second tab is not selected"
        }
        guard state.model(tabs[0].id)?.isLoaded == false else {
            return "the first tab loaded although it was not selected"
        }
        return nil
    }

    private func finish(ok: Bool) {
        guard !finished else { return }
        finished = true
        // Only this window may be on screen: anything else is a stray popup.
        let strays = NSApp.windows.filter { $0.isVisible && $0 !== window }
        if !strays.isEmpty {
            NSLog("Usun smoke: \(strays.count) unexpected window(s) open: \(strays.map { $0.frame })")
        }
        // A page run opens exactly one tab: popup.html's gesture-less popups must not add any.
        let urls = state.list.all.map(\.url)
        let tabsOK = config.scenario != .page || urls.count == 1
        if !tabsOK {
            NSLog("Usun smoke: expected 1 tab, found \(urls.count): \(urls)")
        }
        let result = SmokeConfig.Result(
            ok: ok && strays.isEmpty && tabsOK,
            title: state.selected?.record.title ?? "",
            url: state.selected?.url ?? "",
            elapsedMs: Int(Date().timeIntervalSince(started) * 1000)
        )
        do {
            try config.write(result)
        } catch {
            NSLog("Usun smoke: could not write result: \(error)")
        }
        // Not from inside a publisher callback: quit on the next run-loop turn.
        DispatchQueue.main.async {
            NSApp.terminate(nil)
        }
    }
}
```

- [ ] **Step 9: Build**

Run: `make build 2>&1 | grep -E "error|warning:" | grep -v appintents`
Expected: no output. Fix compile errors with minimal changes. If something in this plan does not compile, correct it in both the code and this plan file, and list the change in the task report.

- [ ] **Step 10: Run the existing smoke pages**

Plan 1's `page` scenario still works with the new code: the start URL opens as the first tab.

Run: `make smoke`
Expected: `SMOKE PASS` for `smoke.html` and `popup.html`. On `popup.html`, `window.open` without a gesture is still blocked, and the result URL is still `popup.html`. A `page` run also fails if the window ends with more than one tab (the log lists their URLs), so a popup that became a tab is caught too.

- [ ] **Step 11: Commit**

```bash
git add App/Sources
git commit -m "feat(app): sidebar tabs with pinning, drag, rename, restore and archive"
```

---

### Task 8: End-to-end smoke test for tabs that survive a relaunch

**Files:**
- Create: `tests/Fixtures/tab-two.html`
- Rewrite: `scripts/smoke.sh`
- Modify: `Makefile` (`smoke` target)

- [ ] **Step 1: Create `tests/Fixtures/tab-two.html`**

```html
<!doctype html>
<html>
<head>
  <meta charset="utf-8">
  <title>Loading</title>
</head>
<body>
  <p>Usun Browser smoke test: second tab</p>
  <script>document.title = "Usun Tab Two";</script>
</body>
</html>
```

- [ ] **Step 2: Replace `scripts/smoke.sh`**

```bash
#!/bin/bash
# End-to-end smoke tests: launch the built app on local pages with throwaway data folders
# and check what it did. Runs every scenario; SMOKE_ONLY=page|popup|session runs one.
#   page     smoke.html renders (its JavaScript sets the title)
#   popup    popup.html's popups are cancelled and don't take over the tab
#   session  two tabs are saved on quit and restored on the next launch (lazily)
# SMOKE_EXPECT / SMOKE_TIMEOUT change the "page" run, to prove the check can fail.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/DerivedData/Build/Products/Debug/Usun Browser.app"
HELPERS="$APP/Contents/Frameworks/Usun Browser Helper"
[ -d "$APP" ] || { echo "App not built: run 'make build'" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# run_app NAME PAGE SCENARIO EXPECTED_TITLE DATA_DIR EXPECTED_URL_PAGE [TIMEOUT]
run_app() {
  local name="$1" page="$2" scenario="$3" expect="$4" data="$5" url_page="$6" timeout="${7:-30}"
  local out="$WORK/$name.json" log="$WORK/$name.log"
  [ -f "$ROOT/tests/Fixtures/$page" ] || { echo "No such fixture: tests/Fixtures/$page" >&2; exit 1; }
  echo "Smoke: $name"

  # --disable-popup-blocking: otherwise Chromium drops popup.html's gesture-less popups
  # before CEF sees them, and the popup test would prove nothing.
  USUN_DATA_ROOT="$data" \
  USUN_SMOKE_URL="file://$ROOT/tests/Fixtures/$page" \
  USUN_SMOKE_TITLE="$expect" \
  USUN_SMOKE_SCENARIO="$scenario" \
  USUN_SMOKE_OUT="$out" \
  USUN_SMOKE_TIMEOUT="$timeout" \
    "$APP/Contents/MacOS/Usun Browser" --disable-popup-blocking >"$log" 2>&1 &
  local pid=$!

  # The app writes its result within the timeout; allow 15 s more to start up.
  local tries=$(( (timeout + 15) * 2 ))
  for _ in $(seq 1 "$tries"); do
    [ -f "$out" ] && break
    sleep 0.5
  done
  for _ in $(seq 1 20); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.5
  done
  if kill -0 "$pid" 2>/dev/null; then
    echo "App did not quit ($name). Log:" >&2
    cat "$log" >&2
    kill "$pid" 2>/dev/null || true
    pkill -f "$HELPERS" 2>/dev/null || true
    exit 1
  fi
  if [ ! -f "$out" ]; then
    echo "No result written ($name). Log:" >&2
    cat "$log" >&2
    exit 1
  fi
  cat "$out"; echo

  # Chromium's code-sign-clone-cleanup helper outlives the browser by design for a
  # moment (it deletes the bundle clone once the browser exits), so allow 5 s.
  for _ in $(seq 1 20); do
    pgrep -f "$HELPERS" >/dev/null || break
    sleep 0.25
  done
  if pgrep -fl "$HELPERS" >&2; then
    echo "Leftover helper processes ($name)" >&2
    exit 1
  fi
  if ! grep -q '"ok":true' "$out"; then
    echo "Smoke result is not ok ($name). Log:" >&2
    cat "$log" >&2
    exit 1
  fi
  # The selected tab must show the expected page (nothing took it over).
  # JSONEncoder writes "/" as "\/", so match the file name only.
  if ! grep -q "\"url\":\"[^\"]*$url_page\"" "$out"; then
    echo "Selected tab is not $url_page ($name)" >&2
    exit 1
  fi
  # Pages also load in an in-memory profile, so check that Chromium really stored the
  # profile on disk ("Preferences" is written only for an on-disk profile).
  if [ ! -f "$data/Profiles/personal/Preferences" ]; then
    echo "Profile was not persisted (in-memory profile?) ($name)" >&2
    ls -la "$data/Profiles/personal" >&2 2>/dev/null || echo "($data/Profiles/personal does not exist)" >&2
    exit 1
  fi
  echo "PASS: $name"
}

ONLY="${SMOKE_ONLY:-}"
want() { [ -z "$ONLY" ] || [ "$ONLY" = "$1" ]; }

if want page; then
  run_app page smoke.html page "${SMOKE_EXPECT:-Usun Smoke OK}" "$WORK/page" smoke.html "${SMOKE_TIMEOUT:-30}"
fi
if want popup; then
  run_app popup popup.html page "Usun Smoke OK" "$WORK/popup" popup.html
fi
if want session; then
  run_app session-write smoke.html session-write "Usun Tab Two" "$WORK/session" tab-two.html
  [ -f "$WORK/session/app.sqlite" ] || { echo "No app.sqlite after session-write" >&2; exit 1; }
  run_app session-check smoke.html session-check "Usun Tab Two" "$WORK/session" tab-two.html
fi
echo "SMOKE PASS"
```

- [ ] **Step 3: Change the Makefile `smoke` target** to:

```make
smoke: build
	scripts/smoke.sh
```

The recipe line starts with a TAB.

- [ ] **Step 4: Run all scenarios**

Run: `make smoke`
Expected: four `PASS:` lines (`page`, `popup`, `session-write`, `session-check`), then `SMOKE PASS`. No `Usun Browser` processes are left afterwards (`pgrep -fl "Usun Browser"` prints nothing).

- [ ] **Step 5: Prove the session check can fail**

Temporarily comment out the two quit-time saves:
- the body of `AppDelegate.applicationShouldTerminate`'s loop (the `controller.state.shutDown()` line);
- the `state.shutDown()` line in `BrowserWindowController.windowWillClose`. `tearDown()` closes the windows after the message loop ends, and this line would save the session a second time, so with only the first line removed `session-check` still passes.

Nothing is then saved on quit except by the 1 s debounce. Then run:

```bash
make build && SMOKE_ONLY=session scripts/smoke.sh; echo "exit=$?"
```

Expected: `session-check` fails, either with `restored tabs are [...]` in the log (the second tab was opened less than 1 s before quit and was never saved) or with a "not ok" result, and the last line is `exit=1`. Restore both lines, rebuild, and run `make smoke` again to see `SMOKE PASS`. Don't commit the broken state.

If `session-check` still passes with the line removed, the 1 s debounce happened to save in time. In that case also remove `scheduleSave()` from `WindowState.newTab`, confirm the failure, then restore everything.

- [ ] **Step 6: Prove the page check can still fail**

Run: `SMOKE_ONLY=page SMOKE_EXPECT="Wrong Title" SMOKE_TIMEOUT=3 scripts/smoke.sh; echo "exit=$?"`
Expected: `"ok":false` and `exit=1`.

- [ ] **Step 7: Commit**

```bash
git add tests/Fixtures/tab-two.html scripts/smoke.sh Makefile
git commit -m "test(smoke): one script for all scenarios, including session save and restore"
```

---

### Task 9: README, plan series and manual checks

**Files:**
- Modify: `README.md`, `docs/superpowers/plans/2026-11-24-usun-browser-01-foundation.md` (series table)

- [ ] **Step 1: README.** Replace the "> Status:" block in `README.md` with:

```markdown
> Status: early development (plan 2A of 7: sidebar tabs). One profile with Pinned and
> Today tabs that are saved and restored, a sidebar address field that understands URLs
> and searches, and Usun Terminal's keyboard shortcuts.
```

Then add this section after "## Getting started" (before "## How it works"):

```markdown
## Keyboard shortcuts

| | Action | Keys |
|---|---|---|
| **Tabs** | New tab | <kbd>⌘</kbd><kbd>T</kbd> |
| | Close tab | <kbd>⌘</kbd><kbd>W</kbd> · middle-click · × on hover |
| | Reopen closed tab | <kbd>⌘</kbd><kbd>⇧</kbd><kbd>T</kbd> |
| | Switch tab | <kbd>⌘</kbd><kbd>1</kbd>–<kbd>9</kbd> · <kbd>⌘</kbd><kbd>⇧</kbd><kbd>[</kbd>/<kbd>]</kbd> · <kbd>⌃</kbd><kbd>Tab</kbd> |
| | Rename / pin tab | Double-click · right-click |
| | Reorder or pin | Drag a tab (onto the line above Today to pin) |
| **Page** | Address field | <kbd>⌘</kbd><kbd>L</kbd> |
| | Back / Forward | <kbd>⌘</kbd><kbd>[</kbd> / <kbd>⌘</kbd><kbd>]</kbd> |
| | Reload | <kbd>⌘</kbd><kbd>R</kbd> |
| | Zoom | <kbd>⌘</kbd><kbd>=</kbd> / <kbd>⌘</kbd><kbd>-</kbd> / <kbd>⌘</kbd><kbd>0</kbd> |
| **Windows** | New window | <kbd>⌘</kbd><kbd>N</kbd> |
| | Close window | <kbd>⌘</kbd><kbd>⇧</kbd><kbd>W</kbd> |
| | Show / hide sidebar | <kbd>⌘</kbd><kbd>S</kbd> |

Today tabs you haven't looked at for 12 hours are archived automatically (they'll be
searchable from the command bar). Pinned tabs stay.
```

- [ ] **Step 2: Plan series.** In `docs/superpowers/plans/2026-11-24-usun-browser-01-foundation.md`, change the start of the Plan 2 row of the "Plan series" table from `| 2 | Profiles and sidebar tabs |` to `| 2 | Profiles and sidebar tabs (split: **2A Tabs** = plan 2026-11-25-usun-browser-02a-tabs.md, done; **2B Profiles** = next) |`. Leave the rest of the row as is; 2B uses its follow-up list.

- [ ] **Step 3: Full check**

Run: `make test && make smoke`
Expected: `Executed 81 tests, with 0 failures`, then `SMOKE PASS`.

- [ ] **Step 4: Commit**

```bash
git add README.md docs/superpowers/plans/2026-11-24-usun-browser-01-foundation.md
git commit -m "docs: tab shortcuts in README; Plan 2 split into 2A tabs and 2B profiles"
```

- [ ] **Step 5: Manual checks** (for the human, with `make run`). Record the results in the final report.

1. **New tabs:**
   - ⌘T opens a blank tab, with the address field focused.
   - Type `example.com` and press Enter: the page loads, and the keyboard goes to the page (pressing Space scrolls it).
2. **Five tabs:**
   - Open five tabs. ⌘1 selects the first, and ⌘9 the last.
   - ⌘⇧] / ⌘⇧[ and ⌃Tab / ⌃⇧Tab cycle through them.
3. **Pinning and order:**
   - Right-click a tab → Pin Tab moves it above the line.
   - Drag a tab onto another to reorder.
   - Drag a tab onto the line to pin it.
4. **Renaming:** double-click a tab, type a name, and press Enter. The name stays after relaunch. Renaming to an empty name brings back the page title. Clicking elsewhere while renaming also keeps the new name; Esc cancels.
5. **Closing:**
   - Close a tab with ⌘W, with the × and with a middle-click.
   - ⌘⇧T brings back the last one.
   - Closing the last tab shows "No tabs open".
6. **Leave site?** On a page with unsaved form input that sets `onbeforeunload`, ⌘W shows "Leave site?". "Stay" keeps the tab. Then select another tab and close the first one with its × (or a middle-click): it is selected, the dialog appears over it, and after "Leave" the tab you came from is selected again. Try https://www.w3schools.com/tags/tryit.asp?filename=tryhtml5_ev_onbeforeunload, or any page you can edit.
7. **New tabs from links:** on a page with links, ⌘-click and middle-click open a background tab next to the current one (with its favicon). A `target=_blank` link opens a selected new tab. In a pinned tab, these open at the top of Today, not in Pinned.
8. **Favicons:** they appear for sites like github.com and wikipedia.org.
9. **Crash panel:** in another tab, open `chrome://crash` from the address field. If it is blocked, kill a renderer with `pkill -f "Usun Browser Helper (Renderer)"`. The crash panel appears, Reload recovers, and the other tabs are fine. Typing a new address in a crashed tab also clears the panel.
10. **Restore:**
    - Quit with ⌘Q and relaunch. The same tabs come back in the same order, with the same selection.
    - Only the selected tab loads; the others load when clicked.
11. **Extra windows:**
    - ⌘N opens an extra window cascaded from the first. Closing it doesn't affect the main window's saved tabs.
    - Close the main window, then press ⌘N: the main window comes back with its tabs (only while an extra window keeps the app running).
12. **Sidebar:** ⌘S hides and shows the sidebar, with an animation.
13. **Zoom:** ⌘= (or ⌘+) / ⌘- / ⌘0 zoom the page in Chrome's preset steps; at the largest or smallest step the menu item is disabled.

## Done when

- `make test`: 81 core tests pass.
- `make smoke`: page, popup, session-write and session-check all pass. That proves:
  - CEF and the sandboxed renderer work;
  - popups don't take over tabs or open new ones;
  - tabs are saved on quit and restored lazily, with the right selection;
  - the profile is on disk;
  - no helper processes are left behind.
- The manual checks above pass, or any failures are recorded with details for a follow-up.
