# First-launch Welcome and Import Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A new install opens with a designed welcome card over the dimmed browser that brings the user's old browser over (Welcome → Bring your stuff over → Importing → All set); File › Import reuses the same card from step 2.

**Architecture:** Pure logic (tiles, selection, stages, totals, welcome flag) lives in UsunCore and is unit-tested. `ImportController` reports structured per-item progress instead of text lines. An app-side `ImportFlowModel` drives a SwiftUI `WelcomeCard`, shown in a borderless child panel (`WelcomePanelController`) over the browser window, the same technique as the command bar (CEF's views cover in-window overlays).

**Tech Stack:** Swift 5, SwiftUI + AppKit, UsunCore Swift package (XCTest), CEF smoke tests (`scripts/smoke.sh`).

Spec: `docs/superpowers/specs/2026-12-21-welcome-import-design.md`.

## Ground rules for every task

- Work on branch `feature/welcome-import` (create it from `main` in Task 1).
- Unit tests: `cd Packages/UsunCore && swift test --filter <TestClass>`; all: `make test`.
- App build: `make build` (Debug). It must finish with no output from `-quiet` other than warnings you introduced (fix those).
- Never touch `vendor/` or `build/`.
- Commit messages: `feat:` / `test:` / `refactor:` / `docs:` prefixes, as the git log does.

## File map

| File | Change | Responsibility |
|---|---|---|
| `Packages/UsunCore/Sources/UsunCore/Import/ImportFlow.swift` | create | `ImportChoiceSummary`, `ImportTile`, `ImportSelection`, `ImportStage`, `ImportTotals`, text helpers |
| `Packages/UsunCore/Tests/UsunCoreTests/Import/ImportFlowTests.swift` | create | tests for the above |
| `Packages/UsunCore/Sources/UsunCore/WelcomeState.swift` | create | the `welcome.pending` setting |
| `Packages/UsunCore/Tests/UsunCoreTests/WelcomeStateTests.swift` | create | its tests |
| `Packages/UsunCore/Sources/UsunCore/SmokeConfig.swift` | modify | scenarios `welcome`, `welcome-check`, `welcome-fresh` |
| `Packages/UsunCore/Tests/UsunCoreTests/SmokeConfigTests.swift` | modify | parse test |
| `App/Sources/Import/ImportController.swift` | modify | `ImportProgressEvent` progress; `ImportChoice.summary` |
| `App/Sources/Import/ImportFlowModel.swift` | create | flow state machine (replaces `ImportSheetModel`) |
| `App/Sources/Import/WelcomeCard.swift` | create | the card: background + one view per step |
| `App/Sources/Import/WelcomePanel.swift` | create | `WelcomePanel` (NSPanel) + `WelcomePanelController` |
| `App/Sources/Import/ImportSheet.swift` | delete | replaced by the card |
| `App/Sources/AppDelegate.swift` | modify | present the card (first launch, File › Import), welcome flag |
| `App/Sources/SmokeRunner.swift` | modify | import progress closure; welcome scenarios |
| `scripts/smoke.sh` | modify | `welcome` runs |
| `README.md`, `CHANGELOG.md` | modify | docs |

---

### Task 1: Branch, and `ImportFlow` tiles

**Files:**
- Create: `Packages/UsunCore/Sources/UsunCore/Import/ImportFlow.swift`
- Test: `Packages/UsunCore/Tests/UsunCoreTests/Import/ImportFlowTests.swift`

- [ ] **Step 1: Create the branch**

```bash
git checkout main && git pull --ff-only && git checkout -b feature/welcome-import
```

- [ ] **Step 2: Write the failing tests**

`Packages/UsunCore/Tests/UsunCoreTests/Import/ImportFlowTests.swift`:

```swift
import XCTest
@testable import UsunCore

final class ImportFlowTests: XCTestCase {
    private func item(_ id: String, _ source: ImportSource, space: Bool = false) -> ImportChoiceSummary {
        ImportChoiceSummary(id: id, source: source, title: id, detail: "", icon: nil, isSpace: space)
    }

    func testTilesGroupItemsByBrowserInImportSourceOrder() {
        let items = [
            item("chrome:Default", .chrome), item("arc:a", .arc, space: true),
            item("chrome:Profile 1", .chrome), item("arc:b", .arc, space: true), item("arc:c", .arc, space: true),
        ]
        let tiles = ImportFlow.tiles(from: items)
        XCTAssertEqual(tiles.map(\.source), [.arc, .chrome])
        XCTAssertEqual(tiles[0].itemIDs, ["arc:a", "arc:b", "arc:c"], "items keep their order")
        XCTAssertEqual(tiles[0].detail, "3 Spaces")
        XCTAssertEqual(tiles[1].detail, "2 profiles")
        XCTAssertEqual(tiles[1].title, "Chrome")
    }

    func testTileDetailIsSingularForOne() {
        XCTAssertEqual(ImportFlow.tiles(from: [item("arc:a", .arc, space: true)])[0].detail, "1 Space")
        XCTAssertEqual(ImportFlow.tiles(from: [item("edge:Default", .edge)])[0].detail, "1 profile")
    }

    func testNoItemsMeansNoTiles() {
        XCTAssertEqual(ImportFlow.tiles(from: []), [])
    }
}
```

- [ ] **Step 3: Run them to see them fail**

Run: `cd Packages/UsunCore && swift test --filter ImportFlowTests`
Expected: compile error, `cannot find 'ImportChoiceSummary' in scope`.

- [ ] **Step 4: Implement**

`Packages/UsunCore/Sources/UsunCore/Import/ImportFlow.swift`:

```swift
import Foundation

/// The UI-free part of one thing that can be imported (an Arc Space or a browser profile).
public struct ImportChoiceSummary: Equatable, Sendable, Identifiable {
    /// "arc:<spaceID>" or "chrome:Profile 1".
    public var id: String
    public var source: ImportSource
    /// "Work" or "Chrome – Person 1".
    public var title: String
    /// "Arc Space · 12 tabs" or "Browser profile".
    public var detail: String
    /// The icon as `ProfileIcon(stored:)` reads it, or nil (a letter).
    public var icon: String?
    /// An Arc Space (else a browser profile).
    public var isSpace: Bool

    public init(id: String, source: ImportSource, title: String, detail: String, icon: String?, isSpace: Bool) {
        self.id = id
        self.source = source
        self.title = title
        self.detail = detail
        self.icon = icon
        self.isSpace = isSpace
    }
}

/// One browser found on this Mac, as a tile of the "Bring your stuff over" step.
public struct ImportTile: Equatable, Sendable, Identifiable {
    public var source: ImportSource
    /// Its items' ids, in the order they were found.
    public var itemIDs: [String]
    /// "3 Spaces", "1 Space", "2 profiles", "1 profile".
    public var detail: String

    public var id: String { source.rawValue }
    public var title: String { source.displayName }
}

/// Pure helpers of the welcome and import card.
public enum ImportFlow {
    /// One tile per browser, in `ImportSource.allCases` order; browsers with no items are left out.
    public static func tiles(from items: [ImportChoiceSummary]) -> [ImportTile] {
        ImportSource.allCases.compactMap { source in
            let own = items.filter { $0.source == source }
            guard !own.isEmpty else { return nil }
            let spaces = own.allSatisfy(\.isSpace)
            let noun = spaces ? (own.count == 1 ? "Space" : "Spaces") : (own.count == 1 ? "profile" : "profiles")
            return ImportTile(source: source, itemIDs: own.map(\.id), detail: "\(own.count) \(noun)")
        }
    }
}
```

- [ ] **Step 5: Run the tests**

Run: `cd Packages/UsunCore && swift test --filter ImportFlowTests`
Expected: 3 tests pass.

- [ ] **Step 6: Commit**

```bash
git add Packages/UsunCore/Sources/UsunCore/Import/ImportFlow.swift Packages/UsunCore/Tests/UsunCoreTests/Import/ImportFlowTests.swift
git commit -m "feat: ImportFlow groups import choices into browser tiles"
```

---

### Task 2: `ImportSelection` and the Import button title

**Files:**
- Modify: `Packages/UsunCore/Sources/UsunCore/Import/ImportFlow.swift`
- Test: `Packages/UsunCore/Tests/UsunCoreTests/Import/ImportFlowTests.swift`

- [ ] **Step 1: Add failing tests** (append inside `ImportFlowTests`)

```swift
    private var twoTiles: [ImportTile] {
        ImportFlow.tiles(from: [
            item("arc:a", .arc, space: true), item("arc:b", .arc, space: true), item("chrome:Default", .chrome),
        ])
    }

    func testEverythingStartsChosen() {
        let selection = ImportSelection(tiles: twoTiles)
        XCTAssertEqual(selection.count, 3)
        XCTAssertTrue(selection.isChosen(tile: twoTiles[0]))
        XCTAssertTrue(selection.isChosen(item: "chrome:Default"))
    }

    func testTogglingATileSetsAllItsItems() {
        var selection = ImportSelection(tiles: twoTiles)
        selection.toggle(tile: twoTiles[0])
        XCTAssertFalse(selection.isChosen(tile: twoTiles[0]))
        XCTAssertEqual(selection.chosen, ["chrome:Default"])
        selection.toggle(tile: twoTiles[0])
        XCTAssertEqual(selection.count, 3)
    }

    func testATileIsChosenWhileAnyOfItsItemsIs() {
        var selection = ImportSelection(tiles: twoTiles)
        selection.set(item: "arc:a", on: false)
        XCTAssertTrue(selection.isChosen(tile: twoTiles[0]), "arc:b is still on")
        selection.set(item: "arc:b", on: false)
        XCTAssertFalse(selection.isChosen(tile: twoTiles[0]))
        // A partly-on tile counts as chosen, so clicking it turns all its items off.
        selection.set(item: "arc:a", on: true)
        selection.toggle(tile: twoTiles[0])
        XCTAssertFalse(selection.isChosen(tile: twoTiles[0]), "a chosen tile toggles off")
        // An unchosen tile turns all its items on.
        selection.toggle(tile: twoTiles[0])
        XCTAssertTrue(selection.isChosen(item: "arc:a") && selection.isChosen(item: "arc:b"))
    }

    func testChosenIDsKeepTheFoundOrder() {
        var selection = ImportSelection(tiles: twoTiles)
        selection.set(item: "arc:a", on: false)
        XCTAssertEqual(selection.orderedChosen, ["arc:b", "chrome:Default"])
    }

    func testImportButtonTitle() {
        XCTAssertEqual(ImportFlow.importButtonTitle(count: 1), "Import 1 Profile")
        XCTAssertEqual(ImportFlow.importButtonTitle(count: 5), "Import 5 Profiles")
        XCTAssertEqual(ImportFlow.importButtonTitle(count: 0), "Import")
    }
```

- [ ] **Step 2: Run to see them fail**

Run: `cd Packages/UsunCore && swift test --filter ImportFlowTests`
Expected: compile error, `cannot find 'ImportSelection' in scope`.

- [ ] **Step 3: Implement** (append to `ImportFlow.swift`)

```swift
/// Which items are chosen. A tile is chosen while any of its items is.
public struct ImportSelection: Equatable, Sendable {
    public let tiles: [ImportTile]
    public private(set) var chosen: Set<String>

    /// Everything starts chosen.
    public init(tiles: [ImportTile]) {
        self.tiles = tiles
        chosen = Set(tiles.flatMap(\.itemIDs))
    }

    public var count: Int { chosen.count }

    /// The chosen ids in the order the items were found.
    public var orderedChosen: [String] { tiles.flatMap(\.itemIDs).filter(chosen.contains) }

    public func isChosen(tile: ImportTile) -> Bool { tile.itemIDs.contains(where: chosen.contains) }

    public func isChosen(item id: String) -> Bool { chosen.contains(id) }

    /// A chosen tile turns all its items off; an unchosen one turns them all on.
    public mutating func toggle(tile: ImportTile) {
        if isChosen(tile: tile) {
            chosen.subtract(tile.itemIDs)
        } else {
            chosen.formUnion(tile.itemIDs)
        }
    }

    public mutating func set(item id: String, on: Bool) {
        if on { chosen.insert(id) } else { chosen.remove(id) }
    }
}
```

and inside `enum ImportFlow`:

```swift
    /// "Import 1 Profile", "Import 5 Profiles"; "Import" when nothing is chosen.
    public static func importButtonTitle(count: Int) -> String {
        switch count {
        case 0: return "Import"
        case 1: return "Import 1 Profile"
        default: return "Import \(count) Profiles"
        }
    }
```

- [ ] **Step 4: Run the tests**

Run: `cd Packages/UsunCore && swift test --filter ImportFlowTests`
Expected: 8 tests pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/UsunCore
git commit -m "feat: ImportSelection keeps browser tiles and their items in step"
```

---

### Task 3: `ImportStage`, per-item counts and `ImportTotals`

**Files:**
- Modify: `Packages/UsunCore/Sources/UsunCore/Import/ImportFlow.swift`
- Test: `Packages/UsunCore/Tests/UsunCoreTests/Import/ImportFlowTests.swift`

- [ ] **Step 1: Add failing tests**

```swift
    func testStagesMoveTheBarForwardAndSayWhatIsHappening() {
        let stages: [ImportStage] = [.waiting, .readingBookmarks, .readingHistory, .readingCookies, .saving, .writingCookies, .done]
        let progress = stages.map(\.progress)
        XCTAssertEqual(progress, progress.sorted(), "never goes back")
        XCTAssertEqual(ImportStage.waiting.progress, 0)
        XCTAssertEqual(ImportStage.done.progress, 1)
        XCTAssertEqual(ImportStage.failed.progress, 1)
        XCTAssertEqual(ImportStage.readingCookies.status, "Reading logins…")
        XCTAssertEqual(ImportStage.writingCookies.status, "Bringing logins…")
        XCTAssertEqual(ImportStage.waiting.status, "Waiting")
        XCTAssertTrue(ImportStage.saving.isRunning)
        XCTAssertFalse(ImportStage.waiting.isRunning)
        XCTAssertFalse(ImportStage.done.isRunning)
    }

    func testCountsLineOfOneProfileLeavesOutZeros() {
        let profile = ImportSummary.Profile(profileID: "p", name: "Work", tabs: 18, bookmarks: 412, history: 0,
                                            cookiesFound: 30, cookiesImported: 29)
        XCTAssertEqual(ImportFlow.countsLine(profile), "18 tabs · 412 bookmarks · 29 cookies")
        XCTAssertEqual(ImportFlow.countsLine(ImportSummary.Profile(profileID: "p", name: "E")), "Nothing to bring over")
        XCTAssertEqual(ImportFlow.countsLine(ImportSummary.Profile(profileID: "p", name: "E", tabs: 1, history: 1)),
                       "1 tab · 1 history entry")
    }

    func testTotalsAddUpCreatedProfiles() {
        let summary = ImportSummary(profiles: [
            .init(profileID: "a", name: "A", tabs: 2, bookmarks: 3, history: 4, savedPasswords: 1),
            .init(profileID: "b", name: "B", tabs: 1, savedPasswords: 2),
            .init(profileID: "", name: "C", tabs: 9, problems: ["failed"]),
        ])
        let totals = ImportTotals(summary: summary)
        XCTAssertEqual(totals.profiles, 2, "a Profile that could not be created doesn't count")
        XCTAssertEqual(totals.tabs, 3)
        XCTAssertEqual(totals.savedPasswords, 3)
        XCTAssertEqual(totals.line, "3 tabs · 3 bookmarks · 4 history entries")
        XCTAssertEqual(ImportTotals(summary: ImportSummary()).line, "")
    }
```

- [ ] **Step 2: Run to see them fail**

Run: `cd Packages/UsunCore && swift test --filter ImportFlowTests`
Expected: compile error, `cannot find type 'ImportStage'`.

- [ ] **Step 3: Implement** (append to `ImportFlow.swift`)

```swift
/// Where one item of a running import is. Reported by the app's ImportController.
public enum ImportStage: Equatable, Sendable {
    case waiting, readingBookmarks, readingHistory, readingCookies, saving, writingCookies, done, failed

    /// How far its progress bar is.
    public var progress: Double {
        switch self {
        case .waiting: return 0
        case .readingBookmarks: return 0.2
        case .readingHistory: return 0.4
        case .readingCookies: return 0.6
        case .saving: return 0.8
        case .writingCookies: return 0.9
        case .done, .failed: return 1
        }
    }

    /// Its status line while running ("Reading logins…"); done and failed rows show their
    /// counts or problems instead.
    public var status: String {
        switch self {
        case .waiting: return "Waiting"
        case .readingBookmarks: return "Reading bookmarks…"
        case .readingHistory: return "Reading history…"
        case .readingCookies: return "Reading logins…"
        case .saving: return "Saving…"
        case .writingCookies: return "Bringing logins…"
        case .done: return "Done"
        case .failed: return "Not imported"
        }
    }

    /// Shows a spinner.
    public var isRunning: Bool { self != .waiting && self != .done && self != .failed }
}

/// What the import brought over, added up over the Profiles it created.
public struct ImportTotals: Equatable, Sendable {
    public var profiles = 0
    public var tabs = 0
    public var bookmarks = 0
    public var history = 0
    public var savedPasswords = 0

    public init(summary: ImportSummary) {
        for profile in summary.profiles {
            savedPasswords += profile.savedPasswords
            guard !profile.profileID.isEmpty else { continue }
            profiles += 1
            tabs += profile.tabs
            bookmarks += profile.bookmarks
            history += profile.history
        }
    }

    /// "41 tabs · 1,028 bookmarks · 9,400 history entries", zeros left out; "" when all are zero.
    public var line: String {
        ImportFlow.join([
            ImportFlow.counted(tabs, "tab"), ImportFlow.counted(bookmarks, "bookmark"),
            ImportFlow.counted(history, "history entry", plural: "history entries"),
        ])
    }
}
```

and inside `enum ImportFlow`:

```swift
    /// One row's counts when done: "18 tabs · 412 bookmarks · 3,210 history entries · 29 cookies".
    public static func countsLine(_ profile: ImportSummary.Profile) -> String {
        let line = join([
            counted(profile.tabs, "tab"), counted(profile.bookmarks, "bookmark"),
            counted(profile.history, "history entry", plural: "history entries"),
            counted(profile.cookiesImported, "cookie"),
        ])
        return line.isEmpty ? "Nothing to bring over" : line
    }

    /// "1 tab", "12 tabs", "5,210 cookies"; nil for zero.
    static func counted(_ count: Int, _ noun: String, plural: String? = nil) -> String? {
        guard count > 0 else { return nil }
        let number = NumberFormatter.localizedString(from: NSNumber(value: count), number: .decimal)
        return "\(number) \(count == 1 ? noun : plural ?? noun + "s")"
    }

    static func join(_ parts: [String?]) -> String {
        parts.compactMap { $0 }.joined(separator: " · ")
    }
```

- [ ] **Step 4: Run the tests**

Run: `cd Packages/UsunCore && swift test --filter ImportFlowTests`
Expected: 11 tests pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/UsunCore
git commit -m "feat: import stages, per-profile counts and totals for the import card"
```

---

### Task 4: `WelcomeState` and the smoke scenarios

**Files:**
- Create: `Packages/UsunCore/Sources/UsunCore/WelcomeState.swift`
- Create: `Packages/UsunCore/Tests/UsunCoreTests/WelcomeStateTests.swift`
- Modify: `Packages/UsunCore/Sources/UsunCore/SmokeConfig.swift` (enum `Scenario`, after `case benchMemory`)
- Modify: `Packages/UsunCore/Tests/UsunCoreTests/SmokeConfigTests.swift`

- [ ] **Step 1: Write the failing tests**

`WelcomeStateTests.swift`:

```swift
import XCTest
@testable import UsunCore

final class WelcomeStateTests: XCTestCase {
    private func makeStore() throws -> BrowserStore {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        _ = try store.profilesCreatingDefault()
        return store
    }

    func testAnExistingInstallIsNeverPending() throws {
        let store = try makeStore()
        XCTAssertFalse(WelcomeState.isPending(in: store))
        try WelcomeState.launched(store: store, isNewInstall: false)
        XCTAssertFalse(WelcomeState.isPending(in: store))
    }

    func testANewInstallIsPendingUntilCleared() throws {
        let store = try makeStore()
        try WelcomeState.launched(store: store, isNewInstall: true)
        XCTAssertTrue(WelcomeState.isPending(in: store))
        // A relaunch (no longer new) keeps it pending: the flow wasn't finished.
        try WelcomeState.launched(store: store, isNewInstall: false)
        XCTAssertTrue(WelcomeState.isPending(in: store))
        try WelcomeState.clear(store: store)
        XCTAssertFalse(WelcomeState.isPending(in: store))
        XCTAssertNil(try store.setting(WelcomeState.pendingKey))
    }
}
```

In `SmokeConfigTests.swift`, add:

```swift
    func testParsesWelcomeScenarios() throws {
        var env = full
        env["USUN_SMOKE_SCENARIO"] = "welcome"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .welcome)
        env["USUN_SMOKE_SCENARIO"] = "welcome-check"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .welcomeCheck)
        env["USUN_SMOKE_SCENARIO"] = "welcome-fresh"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .welcomeFresh)
    }
```

- [ ] **Step 2: Run to see them fail**

Run: `cd Packages/UsunCore && swift test --filter 'WelcomeStateTests|SmokeConfigTests'`
Expected: compile errors (`WelcomeState`, `.welcome` not found).

- [ ] **Step 3: Implement**

`WelcomeState.swift`:

```swift
import Foundation

/// Whether the first-launch welcome still has to be shown: set when the app creates its
/// database, cleared when the user finishes or skips the welcome. Installs that existed
/// before never get it.
public enum WelcomeState {
    public static let pendingKey = "welcome.pending"

    /// At launch, after the store is open. `isNewInstall`: the database file did not exist.
    public static func launched(store: BrowserStore, isNewInstall: Bool) throws {
        if isNewInstall { try store.setSetting(pendingKey, to: "1") }
    }

    public static func isPending(in store: BrowserStore) -> Bool {
        ((try? store.setting(pendingKey)) ?? nil) == "1"
    }

    public static func clear(store: BrowserStore) throws {
        try store.setSetting(pendingKey, to: nil)
    }
}
```

In `SmokeConfig.swift`, inside `enum Scenario` after `case benchMemory = "bench-memory"`:

```swift
        /// First-launch welcome on a fresh data folder with the fake Arc install in
        /// USUN_SMOKE_IMPORT_ROOT: the card shows at Welcome; Get started → Import → All set
        /// → Start browsing imports the Space; pass when the card is gone, the welcome is no
        /// longer pending and the window shows the imported Profile.
        case welcome
        /// Run on the data of a welcome run: no card comes back; pass 2 s after the page loads.
        case welcomeCheck = "welcome-check"
        /// First launch with no other browser: the Welcome step's button is Start browsing;
        /// pass when it closes the card and the welcome is no longer pending.
        case welcomeFresh = "welcome-fresh"
```

Also add `welcome, welcome-check, welcome-fresh` to the scenario list in the doc comment at the top of the file.

- [ ] **Step 4: Run the tests**

Run: `cd Packages/UsunCore && swift test --filter 'WelcomeStateTests|SmokeConfigTests'`
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/UsunCore
git commit -m "feat: welcome.pending setting and welcome smoke scenarios"
```

---

### Task 5: `ImportController` reports per-item progress

**Files:**
- Modify: `App/Sources/Import/ImportController.swift`
- Modify: `App/Sources/Import/ImportSheet.swift:52-62` (temporary, keeps the build green until Task 9 deletes it)
- Modify: `App/Sources/SmokeRunner.swift` (`checkImportStep`, the `progress:` argument)

- [ ] **Step 1: Add the event type and the summary** (top of `ImportController.swift`, after `struct ImportOptions`)

```swift
/// One step of a running import, for one item.
struct ImportProgressEvent {
    let choiceID: String
    let stage: ImportStage
}

extension ImportChoice {
    /// The UI-free part, for UsunCore's ImportFlow.
    var summary: ImportChoiceSummary {
        ImportChoiceSummary(id: id, source: source, title: title, detail: subtitle, icon: arcIcon, isSpace: arcSpace != nil)
    }
}
```

- [ ] **Step 2: Change `run` to events**

In `run(_:options:progress:completion:)`:
- the parameter becomes `progress: @escaping (ImportProgressEvent) -> Void`;
- the wrapper becomes `let progress: (ImportProgressEvent) -> Void = { [weak self] event in guard let self, !self.isCancelled else { return }; progress(event) }`;
- `Self.read(..., isStopped:) { line in DispatchQueue.main.async { progress(line) } }` becomes `{ event in DispatchQueue.main.async { progress(event) } }`;
- the `save` and `writeCookies` calls pass `progress` unchanged (their parameter types change below).

Update the doc comment: "`progress` gets one event per step and item (main thread)".

- [ ] **Step 3: Readings carry their choice id**

In `struct Reading` add the first field:

```swift
        /// The ImportChoice it was read for.
        var choiceID: String
```

In `static func read(_ choices:...)`:
- signature `progress: (ImportProgressEvent) -> Void`;
- the skipped reading: `Reading(choiceID: choice.id, profile: ImportedProfile(name: choice.title), problems: [...], skipped: true)`;
- the normal one: `Reading(choiceID: choice.id, profile: profile, problems: data.problems, undecrypted: data.undecrypted, icons: icons)`.

In `static func read(_ folder:of:options:key:progress:)`, signature `progress: (ImportProgressEvent) -> Void`, and replace the three lines:

```swift
            progress(ImportProgressEvent(choiceID: choice.id, stage: .readingBookmarks))
```
```swift
            progress(ImportProgressEvent(choiceID: choice.id, stage: .readingHistory))
```
```swift
                progress(ImportProgressEvent(choiceID: choice.id, stage: .readingCookies))
```

- [ ] **Step 4: Saving and cookies**

In `save(_:from:summary:progress:completion:)`: parameter `progress: @escaping (ImportProgressEvent) -> Void`; replace `progress("Saving \(reading.profile.name)…")` with:

```swift
        progress(ImportProgressEvent(choiceID: reading.choiceID, stage: .saving))
```

In `run`, the call to `writeCookies` gains the ids:

```swift
                    self.writeCookies(
                        from: 0, ids: readings.map(\.choiceID), cookies: readings.map(\.profile.cookies),
                        summary: summary, progress: progress, completion: completion
                    )
```

`writeCookies` becomes:

```swift
    private func writeCookies(
        from index: Int, ids: [String], cookies: [[ImportedCookie]], summary: ImportSummary,
        progress: @escaping (ImportProgressEvent) -> Void, completion: @escaping (ImportSummary) -> Void
    ) {
        guard index < summary.profiles.count else { return completion(summary) }
        if isStopped {
            var summary = summary
            summary.stopped = true
            return completion(summary)
        }
        let entry = summary.profiles[index]
        let list = cookies[index]
        let next: (ImportSummary) -> Void = { summary in
            // This item is finished: done, or failed when no Profile was created.
            let failed = summary.profiles[index].profileID.isEmpty
            progress(ImportProgressEvent(choiceID: ids[index], stage: failed ? .failed : .done))
            self.writeCookies(from: index + 1, ids: ids, cookies: cookies, summary: summary,
                              progress: progress, completion: completion)
        }
```

The rest of the body is unchanged except that `progress("\(entry.name): importing \(Self.counted(list.count, "cookie"))…")` becomes:

```swift
        progress(ImportProgressEvent(choiceID: ids[index], stage: .writingCookies))
```

- [ ] **Step 5: Update the two callers**

`App/Sources/SmokeRunner.swift`, in `checkImportStep` case 0:

```swift
                progress: { NSLog("Usun smoke: import: %@ %@", $0.choiceID, $0.stage.status) },
```

`App/Sources/Import/ImportSheet.swift` (deleted in Task 9; keep it compiling until then), in `ImportSheetModel.start()`:

```swift
            progress: { [weak self] event in
                guard let self, !self.isStopping else { return }
                self.progress = "\(self.choices.first { $0.id == event.choiceID }?.title ?? ""): \(event.stage.status)"
            },
```

- [ ] **Step 6: Build and run the import smoke test**

Run: `make build && SMOKE_ONLY=import scripts/smoke.sh`
Expected: build succeeds; `PASS`-style output ending with `SMOKE PASS` (the log shows `Usun smoke: import: arc:… Reading bookmarks…` lines).

- [ ] **Step 7: Commit**

```bash
git add App/Sources
git commit -m "refactor: ImportController reports per-item progress events"
```

---

### Task 6: `ImportFlowModel`

**Files:**
- Create: `App/Sources/Import/ImportFlowModel.swift`

- [ ] **Step 1: Write the model**

```swift
import Foundation
import UsunCore

/// The welcome and import card's state: which step it shows, what is chosen, and how far
/// the import is. Main thread.
final class ImportFlowModel: ObservableObject {
    enum Mode { case firstLaunch, menu }
    enum Step: Equatable { case welcome, choose, customize, importing, done }

    let mode: Mode
    let choices: [ImportChoice]
    let tiles: [ImportTile]

    @Published private(set) var step: Step
    @Published var selection: ImportSelection
    @Published var options = ImportOptions()
    /// Chosen browsers that were running when Import was clicked: they must be quit first.
    @Published private(set) var running: [String] = []
    /// The items being imported, in order, and where each one is.
    @Published private(set) var importing: [ImportChoice] = []
    @Published private(set) var stages: [String: ImportStage] = [:]
    @Published private(set) var summary: ImportSummary?
    @Published private(set) var isStopping = false

    /// Called once, when the card should close; with the first imported Profile's id, if any.
    var onFinish: ((_ firstProfileID: String?) -> Void)?

    private let controller: ImportController

    init(controller: ImportController, mode: Mode) {
        self.controller = controller
        self.mode = mode
        choices = controller.choices()
        tiles = ImportFlow.tiles(from: choices.map(\.summary))
        selection = ImportSelection(tiles: tiles)
        step = mode == .firstLaunch ? .welcome : .choose
    }

    /// Nothing to import was found.
    var foundNothing: Bool { tiles.isEmpty }

    /// Tabs come from Arc Spaces only.
    var offersTabs: Bool { choices.contains { $0.arcSpace != nil } }

    var canStart: Bool {
        selection.count > 0
            && ((offersTabs && options.tabs) || options.bookmarks || options.history || options.cookies)
    }

    var importTitle: String { running.isEmpty ? ImportFlow.importButtonTitle(count: selection.count) : "Retry" }

    func choice(_ id: String) -> ImportChoice? { choices.first { $0.id == id } }

    // MARK: Steps

    /// Welcome's button: on to the choices, or straight into the browser when nothing was found.
    func getStarted() {
        foundNothing ? finish() : (step = .choose)
    }

    func customize() { if step == .choose { step = .customize } }
    func back() { if step == .customize { step = .choose } }

    func toggle(tile: ImportTile) {
        selection.toggle(tile: tile)
        running = []
    }

    func set(item id: String, on: Bool) {
        selection.set(item: id, on: on)
        running = []
    }

    /// Import (and Retry): starts unless a chosen browser is running.
    func start() {
        guard step == .choose || step == .customize, canStart else { return }
        let chosen = selection.orderedChosen.compactMap(choice)
        running = controller.runningBrowsers(for: chosen)
        guard running.isEmpty else { return }
        importing = chosen
        stages = Dictionary(uniqueKeysWithValues: chosen.map { ($0.id, ImportStage.waiting) })
        step = .importing
        controller.run(
            chosen, options: options,
            progress: { [weak self] event in self?.stages[event.choiceID] = event.stage },
            completion: { [weak self] summary in
                guard let self else { return }
                self.summary = summary
                self.step = .done
            }
        )
    }

    /// Stop: the import ends after its current step; what came over stays.
    func stop() {
        guard step == .importing, !isStopping else { return }
        isStopping = true
        controller.stop()
    }

    /// Closes the card (Start browsing, Start fresh, Cancel, Close).
    func finish() {
        let first = summary?.profiles.first { !$0.profileID.isEmpty }?.profileID
        let done = onFinish
        onFinish = nil
        done?(first)
    }

    // MARK: Rows

    /// The summary entry of an imported item (index-aligned with `importing`).
    func result(for id: String) -> ImportSummary.Profile? {
        guard let summary, let index = importing.firstIndex(where: { $0.id == id }),
              index < summary.profiles.count else { return nil }
        return summary.profiles[index]
    }

    /// A row's status line: its counts when done, else what it is doing.
    func status(for id: String) -> String {
        let stage = stages[id] ?? .waiting
        if stage == .done, let result = result(for: id) { return ImportFlow.countsLine(result) }
        if stage == .waiting, summary?.stopped == true { return "Not imported (stopped)" }
        return stage.status
    }
}
```

- [ ] **Step 2: Build**

Run: `make build`
Expected: succeeds (the model is unused so far).

- [ ] **Step 3: Commit**

```bash
git add App/Sources/Import/ImportFlowModel.swift
git commit -m "feat: ImportFlowModel drives the welcome and import card"
```

---

### Task 7: `WelcomeCard` (SwiftUI)

**Files:**
- Create: `App/Sources/Import/WelcomeCard.swift`

- [ ] **Step 1: Write the card**

```swift
import AppKit
import SwiftUI
import UsunCore

/// The welcome and import card: a starry Deep Space card with a planet rim, 440 pt wide,
/// showing one step of an ImportFlowModel. Steps slide sideways; the background stays.
struct WelcomeCard: View {
    @ObservedObject var model: ImportFlowModel
    static let width: CGFloat = 440

    var body: some View {
        ZStack {
            WelcomeCardBackground()
            Group {
                switch model.step {
                case .welcome: WelcomeStep(model: model)
                case .choose: ChooseStep(model: model)
                case .customize: CustomizeStep(model: model)
                case .importing, .done where model.summary == nil: ImportingStep(model: model)
                case .done: DoneStep(model: model)
                }
            }
            .id(model.step)
            .transition(Theme.reduceMotion ? .opacity : .push(from: .trailing))
            .padding(24)
        }
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.10)))
        .shadow(color: .black.opacity(0.55), radius: 40, y: 20)
        .shadow(color: Theme.cosmicViolet.opacity(0.18), radius: 60)
        .animation(Theme.reduceMotion ? nil : Theme.spring, value: model.step)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: Background

/// Deep Space, a seeded starfield, and a planet horizon with a cyan → violet rim glow.
struct WelcomeCardBackground: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            RadialGradient(colors: [Color(hex: 0x1D2370), Theme.panel, Color(hex: 0x070B1F)],
                           center: UnitPoint(x: 0.5, y: 1.25), startRadius: 0, endRadius: 520)
            Canvas { context, size in
                var seed: UInt64 = 11
                func next() -> Double {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    return Double(seed >> 33) / Double(1 << 31)
                }
                for _ in 0..<90 {
                    let x = next() * size.width, y = next() * size.height * 0.8, z = next()
                    let r = z < 0.95 ? 0.5 + z * 0.6 : 1.4
                    let alpha = 0.15 + z * 0.6 * (1 - y / size.height)
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r * 2, height: r * 2)),
                                 with: .color(.white.opacity(alpha)))
                }
            }
            // The planet: a wide ellipse whose top edge is the horizon.
            Ellipse()
                .fill(Color(hex: 0x0C1035))
                .overlay(Ellipse().strokeBorder(
                    LinearGradient(colors: [.clear, Theme.astralBlue, Theme.cosmicViolet, Theme.nebulaPurple, .clear],
                                   startPoint: .leading, endPoint: .trailing), lineWidth: 1.5))
                .shadow(color: Theme.astralBlue.opacity(0.35), radius: 18, y: -6)
                .shadow(color: Theme.cosmicViolet.opacity(0.25), radius: 40, y: -14)
                .frame(width: WelcomeCard.width * 1.6, height: 260)
                .offset(y: 226)
        }
        .allowsHitTesting(false)
    }
}

// MARK: Shared pieces

private struct CardTitle: View {
    let text: String
    var body: some View {
        Text(text).font(Theme.display(21)).foregroundColor(Theme.foreground)
    }
}

private struct CardSubtitle: View {
    let text: String
    var body: some View {
        Text(text).font(Theme.ui(12.5)).foregroundColor(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The glowing pill-shaped primary button.
private struct GlowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.ui(13, .semibold))
            .foregroundColor(Theme.foreground)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(Capsule().fill(Theme.signature))
            .shadow(color: Theme.cosmicViolet.opacity(0.5), radius: 12)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

private struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Theme.ui(12.5)).foregroundColor(Theme.muted)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Step dots: Welcome, Bring your stuff over (and Importing), All set.
private struct StepDots: View {
    let index: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<3) { i in
                Capsule().fill(i == index ? Theme.astralBlue : Color.white.opacity(0.2))
                    .frame(width: i == index ? 16 : 6, height: 6)
            }
        }
    }
}

/// An Arc Space's emoji or symbol, else the first letter of its name.
struct ImportItemIcon: View {
    let stored: String?
    let name: String
    var size: CGFloat = 22

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08))
            switch ProfileIcon(stored: stored ?? "") {
            case .emoji(let emoji): Text(emoji).font(.system(size: size * 0.6))
            case .symbol(let symbol): Image(systemName: symbol).font(.system(size: size * 0.5, weight: .medium))
            case .letter:
                Text(String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
                    .font(Theme.ui(size * 0.5, .semibold))
            }
        }
        .foregroundColor(Theme.foreground)
        .frame(width: size, height: size)
    }
}

/// The browser's own app icon from macOS, or a plain globe when it isn't installed.
private struct BrowserIcon: View {
    let source: ImportSource
    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.bundleIdentifier) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 40, height: 40)
        } else {
            Image(systemName: "globe").font(.system(size: 26)).foregroundColor(Theme.muted).frame(width: 40, height: 40)
        }
    }
}

// MARK: 1 · Welcome

private struct WelcomeStep: View {
    @ObservedObject var model: ImportFlowModel

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 84, height: 84)
                .shadow(color: Theme.astralBlue.opacity(0.4), radius: 24)
                .shadow(color: Theme.nebulaPurple.opacity(0.3), radius: 44)
                .padding(.top, 8).padding(.bottom, 16)
            CardTitle(text: "Welcome to Usun Browser")
            CardSubtitle(text: "A calm, private browser with your Profiles in a sidebar.\nNo accounts. No telemetry. Ads blocked.")
                .multilineTextAlignment(.center).padding(.top, 6)
            Button(model.foundNothing ? "Start browsing" : "Get started") { model.getStarted() }
                .buttonStyle(GlowButtonStyle()).keyboardShortcut(.defaultAction).padding(.top, 22)
            StepDots(index: 0).padding(.top, 20)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: 2 · Bring your stuff over

private struct ChooseStep: View {
    @ObservedObject var model: ImportFlowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardTitle(text: model.mode == .menu ? "Import from Another Browser" : "Bring your stuff over")
            if model.foundNothing {
                CardSubtitle(text: "No Arc, Chrome, Brave or Edge data was found on this Mac.").padding(.top, 6)
                HStack { Spacer(); Button("Close") { model.finish() }.buttonStyle(GlowButtonStyle()) }
                    .padding(.top, 22)
            } else {
                CardSubtitle(text: "Found on this Mac. Nothing leaves it.").padding(.top, 4)
                HStack(spacing: 10) {
                    ForEach(model.tiles) { tile in TileView(model: model, tile: tile) }
                }
                .padding(.top, 16)
                DataChips(model: model).padding(.top, 12)
                Button("Customize ›") { model.customize() }
                    .buttonStyle(.plain).font(Theme.ui(11.5)).foregroundColor(Theme.astralBlue).padding(.top, 8)
                ChooseFooter(model: model).padding(.top, 18)
            }
            if model.mode == .firstLaunch { HStack { Spacer(); StepDots(index: 1); Spacer() }.padding(.top, 16) }
        }
    }
}

private struct TileView: View {
    @ObservedObject var model: ImportFlowModel
    let tile: ImportTile

    var body: some View {
        let chosen = model.selection.isChosen(tile: tile)
        Button { model.toggle(tile: tile) } label: {
            VStack(spacing: 6) {
                BrowserIcon(source: tile.source)
                Text(tile.title).font(Theme.ui(12.5, .semibold)).foregroundColor(Theme.foreground)
                Text(tile.detail).font(Theme.ui(10.5)).foregroundColor(Theme.muted)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 12).fill(chosen
                ? AnyShapeStyle(LinearGradient(colors: [Theme.astralBlue.opacity(0.14), Theme.cosmicViolet.opacity(0.10)],
                                               startPoint: .top, endPoint: .bottom))
                : AnyShapeStyle(Color.white.opacity(0.04))))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(chosen ? Theme.astralBlue.opacity(0.55) : Color.white.opacity(0.08)))
            .shadow(color: chosen ? Theme.astralBlue.opacity(0.25) : .clear, radius: 10)
            .overlay(alignment: .topTrailing) {
                if chosen {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 14))
                        .foregroundStyle(Theme.signature).padding(7)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(Theme.crossFade, value: chosen)
    }
}

private struct DataChips: View {
    @ObservedObject var model: ImportFlowModel

    var body: some View {
        HStack(spacing: 6) {
            if model.offersTabs { chip("Tabs & Spaces", $model.options.tabs) }
            chip("Bookmarks", $model.options.bookmarks)
            chip("History", $model.options.history)
            chip("Logins", $model.options.cookies)
        }
    }

    private func chip(_ title: String, _ isOn: Binding<Bool>) -> some View {
        Button { isOn.wrappedValue.toggle() } label: {
            Text(title).font(Theme.ui(11)).foregroundColor(isOn.wrappedValue ? Theme.foreground : Theme.muted)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(isOn.wrappedValue ? Theme.astralBlue.opacity(0.15) : Color.white.opacity(0.05)))
                .overlay(Capsule().strokeBorder(isOn.wrappedValue ? Theme.astralBlue.opacity(0.45) : Color.white.opacity(0.1)))
        }
        .buttonStyle(.plain)
    }
}

private struct ChooseFooter: View {
    @ObservedObject var model: ImportFlowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.running.isEmpty {
                Text("Quit \(Self.list(model.running)), then try again.")
                    .font(Theme.ui(12.5, .medium)).foregroundColor(Theme.red)
            }
            HStack {
                Button(model.mode == .menu ? "Cancel" : "Start fresh") { model.finish() }
                    .buttonStyle(QuietButtonStyle())
                    .keyboardShortcut(model.mode == .menu ? .cancelAction : nil)
                Spacer()
                Button(model.importTitle) { model.start() }
                    .buttonStyle(GlowButtonStyle()).keyboardShortcut(.defaultAction)
                    .disabled(!model.canStart).opacity(model.canStart ? 1 : 0.45)
            }
        }
    }

    /// "Arc", "Arc and Chrome", "Arc, Chrome and Brave".
    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }
}

// MARK: 2b · Customize

private struct CustomizeStep: View {
    @ObservedObject var model: ImportFlowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button("‹ Back") { model.back() }
                .buttonStyle(.plain).font(Theme.ui(11.5)).foregroundColor(Theme.astralBlue)
            CardTitle(text: "Choose what comes over").padding(.top, 6)
            CardSubtitle(text: "Each one becomes a Profile in Usun Browser.").padding(.top, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(model.tiles) { tile in
                        Text(tile.title).font(Theme.ui(12, .semibold)).foregroundColor(Theme.foreground)
                            .padding(.top, 8).padding(.bottom, 2)
                        ForEach(tile.itemIDs, id: \.self) { id in
                            if let choice = model.choice(id) { ItemRow(model: model, choice: choice) }
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 8)
            }
            .frame(maxHeight: 220)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.04)))
            .padding(.top, 12)
            DataChips(model: model).padding(.top, 12)
            ChooseFooter(model: model).padding(.top, 18)
        }
    }
}

private struct ItemRow: View {
    @ObservedObject var model: ImportFlowModel
    let choice: ImportChoice

    var body: some View {
        Toggle(isOn: Binding(get: { model.selection.isChosen(item: choice.id) },
                             set: { model.set(item: choice.id, on: $0) })) {
            HStack(spacing: 9) {
                ImportItemIcon(stored: choice.arcIcon, name: choice.title, size: 20)
                Text(choice.title).font(Theme.ui(12.5)).foregroundColor(Theme.foreground)
                Spacer()
                Text(choice.subtitle).font(Theme.ui(10.5)).foregroundColor(Theme.muted)
            }
        }
        .toggleStyle(.switch).controlSize(.mini).tint(Theme.astralBlue)
        .padding(.vertical, 3)
    }
}

// MARK: 3 · Importing

private struct ImportingStep: View {
    @ObservedObject var model: ImportFlowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardTitle(text: "Bringing it over…")
            ScrollView {
                VStack(spacing: 7) {
                    ForEach(model.importing, id: \.id) { choice in ProgressRow(model: model, choice: choice) }
                }
            }
            .frame(maxHeight: 250).padding(.top, 12)
            if model.options.cookies {
                (Text("🔑 macOS asks once per browser for its “Safe Storage” key. Click ")
                    + Text("Always Allow").bold() + Text(" to bring your logins."))
                    .font(Theme.ui(11)).foregroundColor(Theme.muted)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Theme.astralBlue.opacity(0.07)))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.astralBlue.opacity(0.25)))
                    .padding(.top, 12)
            }
            HStack {
                Spacer()
                Button(model.isStopping ? "Stopping…" : "Stop") { model.stop() }
                    .buttonStyle(QuietButtonStyle()).disabled(model.isStopping)
            }
            .padding(.top, 16)
            if model.mode == .firstLaunch { HStack { Spacer(); StepDots(index: 1); Spacer() }.padding(.top, 12) }
        }
    }
}

private struct ProgressRow: View {
    @ObservedObject var model: ImportFlowModel
    let choice: ImportChoice

    var body: some View {
        let stage = model.stages[choice.id] ?? .waiting
        let problems = model.result(for: choice.id)?.problems ?? []
        HStack(spacing: 10) {
            ImportItemIcon(stored: choice.arcIcon, name: choice.title)
            VStack(alignment: .leading, spacing: 3) {
                Text(choice.title).font(Theme.ui(12.5)).foregroundColor(Theme.foreground)
                Text(model.status(for: choice.id)).font(Theme.ui(10.5))
                    .foregroundColor(stage == .failed ? Theme.red : Theme.muted).lineLimit(1)
                ForEach(problems, id: \.self) { problem in
                    Text(problem).font(Theme.ui(10.5)).foregroundColor(Theme.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if stage.isRunning {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.08))
                            Capsule().fill(Theme.signature).frame(width: geo.size.width * stage.progress)
                                .shadow(color: Theme.astralBlue, radius: 4)
                        }
                    }
                    .frame(height: 3)
                    .animation(.easeOut(duration: 0.3), value: stage.progress)
                }
            }
            Spacer(minLength: 0)
            if stage.isRunning {
                ProgressView().controlSize(.small)
            } else if stage == .done {
                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundColor(Theme.astralBlue)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.04)))
        .opacity(stage == .waiting && model.summary == nil ? 0.45 : 1)
    }
}

// MARK: 4 · All set

private struct DoneStep: View {
    @ObservedObject var model: ImportFlowModel

    var body: some View {
        let summary = model.summary ?? ImportSummary()
        let totals = ImportTotals(summary: summary)
        let created = model.importing.filter { !(model.result(for: $0.id)?.profileID.isEmpty ?? true) }
        let problems = summary.profiles.flatMap { profile in profile.problems.map { "\(profile.name): \($0)" } }
        VStack(spacing: 0) {
            CardTitle(text: totals.profiles > 0 ? "You're all set" : "Nothing came over").padding(.top, 6)
            CardSubtitle(text: totals.profiles == 1
                ? "1 Profile is in your sidebar."
                : "\(totals.profiles) Profiles are in your sidebar. Swipe between them.")
                .padding(.top, 6)
            HStack(spacing: 10) {
                ForEach(created.prefix(6), id: \.id) { choice in
                    ImportItemIcon(stored: choice.arcIcon, name: choice.title, size: 40)
                        .shadow(color: Theme.astralBlue.opacity(0.3), radius: 10)
                }
            }
            .padding(.top, 16)
            VStack(spacing: 4) {
                if !totals.line.isEmpty { Text(totals.line).foregroundColor(Theme.foreground.opacity(0.85)) }
                if summary.stopped { Text("Stopped: the rest was not imported.") }
                if totals.savedPasswords > 0 {
                    Text("\(totals.savedPasswords) saved password\(totals.savedPasswords == 1 ? " was" : "s were") "
                        + "found and not imported (use your password manager's own import).")
                }
                Text("Some sites (Google, banks) may ask you to sign in again.")
                ForEach(problems, id: \.self) { Text($0).foregroundColor(Theme.red) }
            }
            .font(Theme.ui(11.5)).foregroundColor(Theme.muted)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .padding(.top, 14)
            Button("Start browsing") { model.finish() }
                .buttonStyle(GlowButtonStyle()).keyboardShortcut(.defaultAction).padding(.top, 20)
            if model.mode == .firstLaunch { StepDots(index: 2).padding(.top, 18) }
        }
        .frame(maxWidth: .infinity)
    }
}
```

Note: the `switch` in `WelcomeCard.body` must compile: if Swift rejects `case .importing, .done where …`, write it as
`case .importing: ImportingStep(model: model)` and `case .done: if model.summary == nil { ImportingStep(model: model) } else { DoneStep(model: model) }`. (`step` only becomes `.done` together with `summary`, so the second form is equivalent.)

`Color(hex:)` already exists (Theme.swift uses it).

- [ ] **Step 2: Build**

Run: `make build`
Expected: succeeds. Fix any type-check-too-slow errors by splitting the offending expression into `let`s.

- [ ] **Step 3: Commit**

```bash
git add App/Sources/Import/WelcomeCard.swift
git commit -m "feat: WelcomeCard, the starry welcome and import card"
```

---

### Task 8: `WelcomePanel` — the card over the browser window

**Files:**
- Create: `App/Sources/Import/WelcomePanel.swift`

- [ ] **Step 1: Write the panel and its controller**

```swift
import AppKit
import SwiftUI

/// Borderless, transparent window over a browser window's content: the dim layer and the
/// card. A child window (it moves with the browser window); it can become key.
final class WelcomePanel: NSPanel {
    var onCancel: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Esc: Cancel where the card allows it (File › Import, before importing).
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// The dim layer (a blur of the browser behind, darkened) with the card centred.
private struct WelcomeOverlay: View {
    @ObservedObject var model: ImportFlowModel

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            Theme.background.opacity(0.55)
            WelcomeCard(model: model)
        }
        .ignoresSafeArea()
        // Clicks on the dim layer do nothing.
        .contentShape(Rectangle())
        .onTapGesture {}
    }
}

/// Shows one welcome or import card over a browser window, sized to its content area and
/// kept there while the window resizes. Closes with its window.
final class WelcomePanelController: NSObject {
    let model: ImportFlowModel
    private let panel = WelcomePanel()
    private weak var parent: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private(set) var isClosed = false
    var onClose: (() -> Void)?

    init(model: ImportFlowModel, parent: NSWindow) {
        self.model = model
        self.parent = parent
        super.init()
        panel.contentView = NSHostingView(rootView: WelcomeOverlay(model: model))
        panel.onCancel = { [weak self] in
            guard let self, self.model.mode == .menu,
                  self.model.step == .choose || self.model.step == .customize else { return }
            self.model.finish()
        }
        let center = NotificationCenter.default
        for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification] {
            observers.append(center.addObserver(forName: name, object: parent, queue: .main) { [weak self] _ in self?.fit() })
        }
        observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: parent, queue: .main) { [weak self] _ in
            self?.close()
        })
    }

    var isShown: Bool { panel.isVisible }

    func show() {
        guard let parent, !isClosed else { return }
        fit()
        parent.addChildWindow(panel, ordered: .above)
        panel.alphaValue = 0
        if SmokeRunner.isConfigured { panel.orderFront(nil) } else { panel.makeKeyAndOrderFront(nil) }
        NSAnimationContext.runAnimationGroup { $0.duration = Theme.reduceMotion ? 0 : 0.25; panel.animator().alphaValue = 1 }
    }

    /// Closes the card; the browser window gets the keyboard back.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        panel.onCancel = nil
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        if let parent, parent.isVisible, !SmokeRunner.isConfigured { parent.makeKey() }
        onClose?()
    }

    /// Covers the parent's content area (below the title bar's traffic lights row is fine:
    /// the window is full-size content).
    private func fit() {
        guard let parent, !isClosed else { return }
        let content = parent.contentRect(forFrameRect: parent.frame)
        panel.setFrame(content, display: true)
    }
}
```

- [ ] **Step 2: Build**

Run: `make build`
Expected: succeeds.

- [ ] **Step 3: Commit**

```bash
git add App/Sources/Import/WelcomePanel.swift
git commit -m "feat: WelcomePanel shows the card over a dimmed browser window"
```

---

### Task 9: Wire it into the app; remove the old sheet

**Files:**
- Modify: `App/Sources/AppDelegate.swift` (launch in `openFirstWindowIfReady`, the `// MARK: Import` section ~lines 310–347, `validateMenuItem`)
- Delete: `App/Sources/Import/ImportSheet.swift`

- [ ] **Step 1: Remember whether this is a new install** — in `openFirstWindowIfReady`, before `opened = try BrowserStore.open(at: paths.database)`:

```swift
        let isNewInstall = !FileManager.default.fileExists(atPath: paths.database.path)
```

and right after `DevToolsSettings.shared.load(from: opened.store)`:

```swift
        do {
            try WelcomeState.launched(store: opened.store, isNewInstall: isNewInstall)
        } catch {
            NSLog("Usun: could not save the welcome state: %@", "\(error)")
        }
```

- [ ] **Step 2: Show the welcome after the first window opens** — in `openFirstWindowIfReady`, after `if !SmokeRunner.isConfigured { NSApp.activate(ignoringOtherApps: true) }`:

```swift
        // The first-launch welcome (smoke runs only in their welcome scenarios).
        let welcomeScenarios: [SmokeConfig.Scenario] = [.welcome, .welcomeFresh, .welcomeCheck]
        if WelcomeState.isPending(in: opened.store), smoke.map({ welcomeScenarios.contains($0.scenario) }) ?? true {
            presentImportFlow(on: controller, mode: .firstLaunch)
        }
```

- [ ] **Step 3: Replace the import section.** Replace everything from `/// The import sheet, while one is open` through the end of `presentImport(on:)` with:

```swift
    /// The welcome or import card, while one is open (only one in the app at a time).
    private var importCard: WelcomePanelController?

    /// The open card's model (smoke tests drive it).
    var currentImportFlow: ImportFlowModel? { importCard?.model }

    /// Whether File › Import can start one: no card is open and no import runs.
    private var canImport: Bool { importCard == nil && ImportController.current == nil }

    /// Shows the welcome (first launch) or import (File › Import) card over the controller's
    /// window. Finishing it closes it, shows the first imported Profile if it still exists,
    /// and, at first launch, marks the welcome as done.
    private func presentImportFlow(on controller: BrowserWindowController, mode: ImportFlowModel.Mode) {
        guard let profiles = profileManager, let window = controller.window, window.attachedSheet == nil,
              canImport, !UBEngine.isQuitting else { return }
        let model = ImportFlowModel(controller: ImportController(profiles: profiles), mode: mode)
        let card = WelcomePanelController(model: model, parent: window)
        card.onClose = { [weak self, weak card] in
            if let self, self.importCard === card { self.importCard = nil }
        }
        model.onFinish = { [weak self, weak card, weak controller] firstProfileID in
            if mode == .firstLaunch, let store = self?.profileManager?.store {
                do { try WelcomeState.clear(store: store) } catch {
                    NSLog("Usun: could not save the welcome state: %@", "\(error)")
                }
            }
            card?.close()
            // The user may have deleted it meanwhile.
            guard let firstProfileID, self?.profileManager?.profile(firstProfileID) != nil else { return }
            controller?.switchProfile(to: firstProfileID)
        }
        importCard = card
        card.show()
    }
```

Change `usunImport` to:

```swift
    @objc func usunImport(_ sender: Any?) {
        if let controller = keyController { presentImportFlow(on: controller, mode: .menu) }
    }
```

`validateMenuItem`'s `usunImport` case stays `return keyController?.window?.attachedSheet == nil && canImport`.

- [ ] **Step 4: Delete the old sheet**

```bash
git rm App/Sources/Import/ImportSheet.swift
```

`make build` regenerates the Xcode project (xcodegen), so the deleted file drops out. Search for leftovers: `grep -rn "ImportSheet" App/Sources` must print nothing.

- [ ] **Step 5: Build and run the existing smoke tests that touch launch and import**

Run: `make build && SMOKE_ONLY=page scripts/smoke.sh && SMOKE_ONLY=import scripts/smoke.sh && SMOKE_ONLY=session scripts/smoke.sh`
Expected: each ends with `SMOKE PASS` (fresh smoke data folders now get `welcome.pending`, but the card is not shown outside the welcome scenarios, so no stray window).

- [ ] **Step 6: Commit**

```bash
git add -A App/Sources
git commit -m "feat: first-launch welcome card; File › Import uses the same card"
```

---

### Task 10: Smoke scenarios `welcome`, `welcome-check`, `welcome-fresh`

**Files:**
- Modify: `App/Sources/SmokeRunner.swift` (`check()` switch; a new step function near `checkImportStep`)
- Modify: `scripts/smoke.sh` (after the `if want import; then … fi` block; the usage comment at the top)

- [ ] **Step 1: Runner steps** — add to the `switch config.scenario` in `check()`:

```swift
        case .welcome, .welcomeFresh:
            checkWelcomeStep(title: title, onFirstProfile: onFirstProfile)
        case .welcomeCheck:
            guard title == Self.firstPageTitle, Date().timeIntervalSince(started) > 2 else { return }
            let flow = (NSApp.delegate as? AppDelegate)?.currentImportFlow
            if flow != nil { return fail("the welcome came back after it was finished") }
            if WelcomeState.isPending(in: session.profiles.store) { return fail("the welcome is still pending") }
            finish(ok: true)
```

and the step function (next to `checkImportStep`; it reuses `dockStep` as the step counter like the other multi-step scenarios):

```swift
    /// welcome / welcome-fresh: drives the first-launch card as a user would.
    private func checkWelcomeStep(title: String, onFirstProfile: Bool) {
        let flow = (NSApp.delegate as? AppDelegate)?.currentImportFlow
        let store = session.profiles.store
        switch dockStep {
        case 0:
            guard title == Self.firstPageTitle else { return }
            guard let flow, flow.step == .welcome else { return fail("no welcome card at first launch") }
            if config.scenario == .welcomeFresh {
                guard flow.foundNothing else { return fail("expected no browser to import, found \(flow.tiles.map(\.title))") }
            } else {
                guard flow.tiles.map(\.source) == [.arc] else { return fail("expected the Arc tile, found \(flow.tiles.map(\.title))") }
            }
            flow.getStarted()
        case 1:
            if config.scenario == .welcomeFresh {
                guard flow == nil else { return fail("Start browsing did not close the card") }
                guard !WelcomeState.isPending(in: store) else { return fail("the welcome is still pending") }
                return finish(ok: true)
            }
            guard let flow, flow.step == .choose, flow.canStart else { return }
            flow.start()
        case 2:
            guard let flow, flow.step == .done, let summary = flow.summary else { return }
            guard summary.profiles.count == 1, !(summary.profiles.first?.profileID.isEmpty ?? true) else {
                return fail("the welcome import made \(summary.profiles.map(\.problems))")
            }
            flow.finish()
        case 3:
            guard flow == nil else { return fail("Start browsing did not close the card") }
            guard !WelcomeState.isPending(in: store) else { return fail("the welcome is still pending") }
            guard !onFirstProfile, state.profileRecord.name == "Smoke Space" else { return }
            return finish(ok: true)
        default:
            return
        }
        NSLog("Usun smoke: welcome step \(dockStep) done")
        dockStep += 1
    }
```

- [ ] **Step 2: smoke.sh runs** — after the import block:

```bash
if want welcome; then
  # First launch with nothing to import: Start browsing closes the card.
  run_app welcome-fresh smoke.html welcome-fresh "Usun Smoke OK" "$WORK/welcome-fresh" smoke.html
  # First launch with a fake Arc install: the card imports it; a relaunch shows no card.
  welcome_src="$WORK/welcome-src"
  python3 -I "$ROOT/scripts/make-import-fixture.py" "$welcome_src" "usun-smoke-safe-storage" \
    "file://$ROOT/tests/Fixtures/smoke.html" "file://$ROOT/tests/Fixtures/tab-two.html"
  USUN_SMOKE_IMPORT_ROOT="$welcome_src" USUN_SMOKE_IMPORT_PASSWORD="usun-smoke-safe-storage" \
    run_app welcome smoke.html welcome "Usun Smoke OK" "$WORK/welcome" "smoke.html?favorite"
  run_app welcome-check smoke.html welcome-check "Usun Smoke OK" "$WORK/welcome" smoke.html
  if [ -n "$(sqlite3 "$WORK/welcome/app.sqlite" "SELECT value FROM settings WHERE key = 'welcome.pending'")" ]; then
    echo "welcome.pending is still set after the welcome (welcome)" >&2
    exit 1
  fi
fi
```

Add `welcome` to the `SMOKE_ONLY=` list in the comment on line 3, and a short description next to the other scenario descriptions:

```
#   welcome  first launch: the welcome card shows; with nothing to import Start browsing
#            closes it; with a fake Arc install it imports through the card; a relaunch
#            shows no card and welcome.pending is gone
```

Check: `run_app`'s 6th argument is the expected URL page; if `run_app` compares it with the selected tab's URL and the welcome run ends on the imported Profile's selected tab, use the URL that tab shows (look at the result JSON's `url` on the first run and set the argument to match, `smoke.html?favorite` or `tab-two.html`).

- [ ] **Step 3: Run**

Run: `make build && SMOKE_ONLY=welcome scripts/smoke.sh`
Expected: `welcome-fresh`, `welcome`, `welcome-check` each print their JSON with `"ok":true`, then `SMOKE PASS`.

- [ ] **Step 4: Run the whole smoke suite**

Run: `scripts/smoke.sh`
Expected: `SMOKE PASS`.

- [ ] **Step 5: Commit**

```bash
git add App/Sources/SmokeRunner.swift scripts/smoke.sh
git commit -m "test: welcome smoke scenarios drive the first-launch card"
```

---

### Task 11: Docs, and the on-screen check

**Files:**
- Modify: `README.md` (section `## Import`)
- Modify: `CHANGELOG.md` (top of `## Unreleased`)

- [ ] **Step 1: README** — replace the first sentence of `## Import` ("File › Import from Another Browser… brings your old browser over.") with:

```markdown
The first time you open Usun Browser, a welcome card over the window offers to bring your
old browser over: pick the browsers it found (Customize picks single Spaces or profiles),
watch each Profile come in, and start browsing. Later, File › Import from Another Browser…
opens the same card.
```

- [ ] **Step 2: CHANGELOG** — under `## Unreleased`, add at the top:

```markdown
### First-launch welcome and import (2026-12-21)

**Added**
- A welcome card on the very first launch, over the dimmed browser window, in the
  installer's look (starfield, planet rim glow): Welcome → Bring your stuff over →
  Importing → All set. Installs from before never see it; quitting midway shows it again
  next launch until it is finished or skipped (Start fresh).
- Bring your stuff over shows one tile per browser found (its real icon, "3 Spaces",
  "2 profiles"), all chosen; chips for Tabs & Spaces, Bookmarks, History and Logins;
  Customize to pick single Spaces and profiles.
- Importing shows a row per Profile with its live step, a progress bar and a ✓ with its
  counts; All set shows the new Profiles and the totals.

**Changed**
- File › Import from Another Browser… opens the same card (from Bring your stuff over)
  instead of the old checkbox sheet.
```

- [ ] **Step 3: Unit tests and build once more**

Run: `make test && make build`
Expected: all tests pass; build succeeds.

- [ ] **Step 4: Commit**

```bash
git add README.md CHANGELOG.md
git commit -m "docs: first-launch welcome and import"
```

- [ ] **Step 5: On-screen check (user)** — build Release and open it on a throwaway data folder so the user sees the first launch without touching their own data:

```bash
make release
USUN_DATA_ROOT="$(mktemp -d)" "build/DerivedData/Build/Products/Release/Usun Browser.app/Contents/MacOS/Usun Browser"
```

Ask the user to check: every step's look; tile toggling and Customize; a real import from their browsers (Keychain prompt, progress rows, All set); Esc doing nothing at first launch; File › Import opening the card at step 2 with Cancel. Their own data folder is untouched because `USUN_DATA_ROOT` points elsewhere.

- [ ] **Step 6: Merge** (only after the user approves the on-screen check)

```bash
git checkout main && git merge --no-ff feature/welcome-import -m "Merge branch 'feature/welcome-import'" && git branch -d feature/welcome-import && git push origin main
```
