# Usun Browser — Plan 2B: Profiles Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The USUN brand look, plus several fully isolated Profiles per window (own cookies, logins, storage), as in Usun Terminal:
- profile icons at the bottom of the sidebar;
- switching with a click, ⌥⌘1–9, ⌥⌘↑/↓ or a two-finger swipe on the sidebar;
- a sidebar that slides and a window tint in the profile's color;
- a profile title row;
- a New/Edit Profile sheet (name, emoji, color, delete);
- the sidebar sliding out at the left edge while hidden;
- an end-to-end test that proves cookies never cross profiles and survive a relaunch.

**Architecture:**
- **Brand (Task 6):** the browser takes on the USUN Brand Identity Guidelines (`docs/brand/usun-brand-guidelines.md`, spec §5):
  - Deep Space / Midnight Navy surfaces with Astral Blue accents;
  - the signature gradient used only for selection and primary buttons;
  - Inter for interface text and Sora for headings, bundled under the OFL;
  - a brand-first profile palette.
- **UsunCore** gains:
  - the brand-first profile palette and the suggestion rule;
  - `p-` profile ids;
  - safe profile update and delete in `BrowserStore` (UPDATE, never REPLACE; delete cleans settings);
  - the orphan-folder rule for deleted profiles.
- **The engine bridge** gains cookie access per profile (set, read, flush) through `CefCookieManager`.
- **The app:**
  - A `ProfileManager` (one per app) owns the profile list and creates each profile's Chromium context on first use.
  - A `WindowSession` (one per window) holds one `WindowState` per profile shown in that window and switches between them. Profiles in the background keep their tabs running.
  - The window controller rebinds to the session's current state on every switch.

**Tech Stack:** Swift 5 mode (app) / Swift 6 (UsunCore), SwiftUI + AppKit, Objective-C++, CEF 158.0.3, SQLite3, XCTest.

**Spec:** `docs/superpowers/specs/2026-11-24-usun-browser-design.md` §3 (profiles isolation), §4 (Profiles), §5 (visual design: USUN brand), §6.1 (sidebar), §6.3 (Profiles in the UI), §6.6.
**Builds on:** Plans 1 and 2A (merged to `main`). Read `App/Sources/WindowState.swift`, `AppDelegate.swift`, `BrowserWindowController.swift` and `SidebarView.swift` before starting.

---

## Decisions (read before starting)

- **Brand:** the USUN Brand Identity Guidelines v1.0 (`docs/brand/usun-brand-guidelines.md`) replace the earlier "match Usun Terminal's palette" rule (spec §5 is already updated).
  - **Profile colors:** brand-first. Astral Blue, Cosmic Violet and Nebula Purple come first, then 5 muted companions (teal, green, amber, rose and silver) so profiles stay easy to tell apart.
  - **Emoji icons** stay as in Usun Terminal.
  - **The first profile is Astral Blue.** A one-time migration (schema v2) recolors an existing `personal` profile that still has Plan 2A's default amber.
  - **Fonts:** Inter and Sora are committed to the repo (SIL OFL 1.1, with license files) from google/fonts at a pinned commit, checked by SHA-256.

- **Ids:**
  - New profiles get ids `p-` plus 8 hex digits (`ProfileRecord.newID()`).
  - The first profile keeps the id `personal`, which is Plan 1's data folder with the user's logins.
  - Both are valid `AppPaths.isValidProfileID` ids and never collide with Chromium's own folders in `Profiles/`.
- **A window shows one profile at a time:**
  - Each profile the window has shown gets its own `WindowState` (its tabs), created on the first switch to it.
  - Switching hides one state's tabs and shows the other's. Tabs of background profiles keep running, as Usun Terminal's sessions do.
  - The main window saves every profile's tabs and remembers which profile it shows (setting `currentProfile`).
  - Extra windows (⌘N) start on the key window's profile and save nothing, as in Plan 2A.
- **Isolation:** each profile is its own `CefRequestContext` whose `cache_path` is `Profiles/<id>/`. That folder is a direct child of the CEF root, which is required for on-disk storage (see the Plan 1 notes). Contexts are created on first use and kept until quit.
- **Deleting a profile:**
  1. The user confirms.
  2. Every window closes that profile's tabs without saving.
  3. The row is deleted from the store. Its tabs (open and archived) go by `ON DELETE CASCADE`, and its `selectedTab.<id>` and `currentProfile` settings are cleaned up.
  4. Its folder `Profiles/<id>/` is removed at the **next launch**, by `ProfileManager.removeOrphanFolders()`, because Chromium may keep files in it open until it quits.

  The last profile can't be deleted.
- **Store traps (from the 2A core review):**
  - Never use `INSERT OR REPLACE` on `profiles`: a replace deletes the row first, and the cascade deletes the profile's tabs. Renames use `UPDATE` (`updateProfile`), with a test proving the tabs survive.
  - Future migrations that rebuild `profiles` must turn foreign keys off *before* `BEGIN` and run `PRAGMA foreign_key_check`. This is recorded as a comment in `migrate()`.
- **Swipe:** a two-finger horizontal swipe on the sidebar (trackpad, more than about 50 pt, mostly horizontal) switches to the next or previous profile. Vertical scrolling of the tab list is unaffected. It's implemented with a local `scrollWheel` event monitor in the window controller.
- **Sidebar hover-reveal:** while the sidebar is hidden (⌘S), moving the pointer to the window's left edge slides it out *over* the page. Leaving the sidebar slides it back. ⌘S, ⌘T and ⌘L still show it for good.
- **Isolation smoke test:**
  - `profiles-write` sets a persistent cookie in profile 1, creates profile 2, switches to it and opens `tab-two.html`. It checks that profile 1 has the cookie and profile 2 doesn't, then flushes the cookie store.
  - `profiles-check` relaunches on the same data. It checks that profile 2 is still the shown profile with its tab, that profile 1's saved tab is still `smoke.html`, and that the cookie is still in profile 1 only.
- **Deferred:**
  - Reordering profiles by drag → Plan 6.
  - Moving a tab to another profile → not planned. Its URL would need reopening, logged out, in the other profile.

## File map

```
Packages/UsunCore/Sources/UsunCore/
  ProfilePalette.swift      NEW  brand-first profile colors, Terminal's emoji icons, suggestion, hex parsing
  Models.swift              MOD  + ProfileRecord.newID(), SettingKey.currentProfile
  Database.swift            MOD  + changes (rows changed by the last statement)
  BrowserStore.swift        MOD  + updateProfile, deleteProfile, BrowserStoreError.noSuchProfile, schema v2 (brand recolor), migration note
  AppPaths.swift            MOD  + orphanProfileFolders(existingIDs:folderNames:)
  SmokeConfig.swift         MOD  + profiles-write / profiles-check scenarios
Packages/UsunCore/Tests/UsunCoreTests/
  ProfilePaletteTests.swift NEW
  BrowserStoreTests.swift, DatabaseTests.swift, AppPathsTests.swift, SmokeConfigTests.swift  MOD
docs/brand/usun-brand-guidelines.md  (already in the repo)
App/Resources/Fonts/
  Inter[opsz,wght].ttf, Sora[wght].ttf, OFL-Inter.txt, OFL-Sora.txt, README.md   NEW (Task 6)
project.yml, App/Info.plist  MOD  bundle the Fonts folder (ATSApplicationFontsPath)
App/Sources/Engine/
  UBCookie.h / UBCookie.mm  NEW  one cookie (name, value, domain, path, flags, expiry)
  UBProfileContext.h / .mm  MOD  + setCookie, cookiesForURL, flushCookies
  UsunBrowser-Bridging-Header.h  MOD  + UBCookie.h
App/Sources/
  ProfileManager.swift      NEW  profiles + request contexts (one per app)
  WindowSession.swift       NEW  one WindowState per profile in a window; switching
  SessionViews.swift        NEW  SessionBackground, SessionSidebar, ProfileBar, ProfileButton
  ProfileEditor.swift       NEW  New / Edit Profile sheet view
  WindowState.swift         MOD  + discard()
  SidebarView.swift         MOD  + profile title row; focus rule on appear
  Theme.swift               MOD  brand tokens, Theme.ui / Theme.display fonts, signature gradient (Task 6); + Color(profileHex:)
  Panels.swift, AboutWindowController.swift  MOD  brand fonts and buttons (Task 6)
  BrowserWindowController.swift  REWRITE  session binding, swipe, hover-reveal, profile menu actions
  AppDelegate.swift         REWRITE  ProfileManager, sessions, profile editor / delete
  MainMenu.swift            MOD  + Profile menu
  SmokeRunner.swift         REWRITE  session-aware, profiles scenarios
scripts/smoke.sh            MOD  + profiles runs
README.md                   MOD  profile shortcuts, status
```

Branch: create `feat/profiles` from `main` before Task 1.

---

### Task 1: Palette and profile ids

**Files:**
- Create: `Packages/UsunCore/Sources/UsunCore/ProfilePalette.swift`, `Packages/UsunCore/Tests/UsunCoreTests/ProfilePaletteTests.swift`
- Modify: `Packages/UsunCore/Sources/UsunCore/Models.swift`

- [ ] **Step 1: Create the branch**

Run: `cd /Users/galt/galt-tools/browser && git switch -c feat/profiles`

- [ ] **Step 2: Write the failing tests** in `ProfilePaletteTests.swift`

```swift
import XCTest
@testable import UsunCore

final class ProfilePaletteTests: XCTestCase {
    private func profile(_ id: String, icon: String, color: String) -> ProfileRecord {
        ProfileRecord(id: id, name: id, icon: icon, color: color, position: 0)
    }

    func testPaletteIsBrandFirst() {
        // USUN brand: Astral Blue, Cosmic Violet, Nebula Purple, then muted companions.
        XCTAssertEqual(ProfilePalette.colors, ["#00c2ff", "#6366ff", "#8b5cf6", "#2dd4bf", "#4ade80", "#f5a524", "#fb7185", "#a1a9bc"])
        XCTAssertEqual(ProfilePalette.icons.count, 16)
        XCTAssertEqual(ProfilePalette.icons.first, "⚡")
        XCTAssertEqual(ProfileRecord.firstProfile.color, "#00c2ff")
    }

    func testSuggestionPicksTheFirstUnusedIconAndColor() {
        XCTAssertEqual(ProfilePalette.suggestion(existing: []).icon, "⚡")
        XCTAssertEqual(ProfilePalette.suggestion(existing: []).color, "#00c2ff")
        let next = ProfilePalette.suggestion(existing: [.firstProfile])
        XCTAssertEqual(next.icon, "🪐")
        XCTAssertEqual(next.color, "#6366ff")
    }

    func testSuggestionComparesColorsIgnoringCase() {
        let next = ProfilePalette.suggestion(existing: [profile("a", icon: "🔥", color: "#00C2FF")])
        XCTAssertEqual(next.color, "#6366ff")
        XCTAssertEqual(next.icon, "⚡")
    }

    func testSuggestionCyclesOnceEverythingIsUsed() {
        let all = ProfilePalette.colors.enumerated().map { index, color in
            profile("p\(index)", icon: ProfilePalette.icons[index], color: color)
        }
        XCTAssertEqual(ProfilePalette.suggestion(existing: all).color, ProfilePalette.colors[0])
        XCTAssertEqual(ProfilePalette.suggestion(existing: all).icon, ProfilePalette.icons[8])
    }

    func testHexColorsParse() {
        XCTAssertEqual(ProfilePalette.rgb(fromHex: "#00c2ff"), 0x00C2FF)
        XCTAssertEqual(ProfilePalette.rgb(fromHex: "00C2FF"), 0x00C2FF)
        XCTAssertNil(ProfilePalette.rgb(fromHex: "#fff"))
        XCTAssertNil(ProfilePalette.rgb(fromHex: "#zzzzzz"))
    }

    func testNewProfileIDsAreSafeAndUnique() {
        let a = ProfileRecord.newID()
        let b = ProfileRecord.newID()
        XCTAssertTrue(a.hasPrefix("p-"))
        XCTAssertEqual(a.count, 10)
        XCTAssertTrue(AppPaths.isValidProfileID(a))
        XCTAssertNotEqual(a, b)
    }
}
```

- [ ] **Step 3: Run them to verify they fail**

Run: `cd Packages/UsunCore && swift test --filter ProfilePaletteTests`
Expected: compile error `cannot find 'ProfilePalette' in scope`.

- [ ] **Step 4: Create `ProfilePalette.swift`**

```swift
import Foundation

/// Profile colors and icons. Colors are brand-first (USUN brand guidelines §03, spec §5):
/// Astral Blue, Cosmic Violet and Nebula Purple, then muted companions so profiles stay
/// easy to tell apart. The emoji icons are Usun Terminal's (src/main.ts ICONS).
public enum ProfilePalette {
    public static let colors = [
        "#00c2ff", "#6366ff", "#8b5cf6", "#2dd4bf", "#4ade80", "#f5a524", "#fb7185", "#a1a9bc",
    ]
    public static let icons = [
        "⚡", "🪐", "🔥", "💰", "🌸", "🧪", "🛠", "🎮", "🚀", "🌙", "🐳", "📦", "🧠", "🎨", "🏠", "💼",
    ]

    /// Icon and color for a new profile: the first ones no profile uses yet. Once every
    /// one is taken, it cycles through the palette by the number of profiles.
    public static func suggestion(existing: [ProfileRecord]) -> (icon: String, color: String) {
        let usedIcons = Set(existing.map(\.icon))
        let usedColors = Set(existing.map { $0.color.lowercased() })
        let icon = icons.first { !usedIcons.contains($0) } ?? icons[existing.count % icons.count]
        let color = colors.first { !usedColors.contains($0) } ?? colors[existing.count % colors.count]
        return (icon, color)
    }

    /// "#rrggbb" or "rrggbb" as 0xRRGGBB, or nil if it isn't a 6-digit hex color.
    public static func rgb(fromHex hex: String) -> UInt32? {
        var digits = hex.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
        return UInt32(digits, radix: 16)
    }
}
```

- [ ] **Step 5: Add to `Models.swift`**, after the `ProfileRecord` struct:

```swift
extension ProfileRecord {
    /// An id for a new profile: "p-" and 8 random hex digits. The prefix keeps it apart
    /// from Chromium's own folders in Profiles/ and marks the folder as ours (AppPaths).
    public static func newID() -> String {
        "p-" + String(UUID().uuidString.lowercased().prefix(8))
    }
}
```

Change the first profile's color in `ProfileRecord.firstProfile` from `"#f5a524"` to `"#00c2ff"` (Astral Blue, the brand's primary accent). Keep its id `personal`, name `Personal` and icon `⚡`. If an existing test asserts the old amber value, update it.

Also add to the `SettingKey` enum:

```swift
    /// The profile the main window shows (restored at launch).
    public static let currentProfile = "currentProfile"
```

- [ ] **Step 6: Run the tests to verify they pass**

Run: `swift test --filter ProfilePaletteTests`
Expected: `Executed 6 tests, with 0 failures`

- [ ] **Step 7: Commit**

```bash
cd /Users/galt/galt-tools/browser
git add Packages/UsunCore
git commit -m "feat(core): brand-first profile palette and p- profile ids"
```

---

### Task 2: Safe profile update and delete in the store

**Files:**
- Modify: `Packages/UsunCore/Sources/UsunCore/Database.swift`, `Packages/UsunCore/Sources/UsunCore/BrowserStore.swift`
- Test: `Packages/UsunCore/Tests/UsunCoreTests/DatabaseTests.swift`, `Packages/UsunCore/Tests/UsunCoreTests/BrowserStoreTests.swift`

The current files are the result of Plan 2A plus its review fixes. Read them first. Reuse the existing test helpers in `BrowserStoreTests` (for example `makeStore()` and `tab(...)`); if they differ from what's written below, adapt the calls rather than the intent.

- [ ] **Step 1: Write the failing tests**

Add to `DatabaseTests`:

```swift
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
```

Add to `BrowserStoreTests`. These build their own tab records, so they don't depend on the helper's signature.

```swift
    private func record(_ id: String, profile: String, _ section: TabSection = .today, _ position: Int = 0) -> TabRecord {
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        return TabRecord(id: id, profileID: profile, section: section, position: position,
                         url: "https://example.com/\(id)", lastActive: date, created: date)
    }

    private func storeWithTwoProfiles() throws -> BrowserStore {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        _ = try store.profilesCreatingDefault()
        try store.insertProfile(ProfileRecord(id: "p-0000work", name: "Work", icon: "💼", color: "#6aa8ff", position: 1))
        return store
    }

    func testUpdateProfileChangesItButKeepsItsTabs() throws {
        let store = try storeWithTwoProfiles()
        try store.replaceOpenTabs(profileID: "p-0000work", with: [record("a", profile: "p-0000work")])
        try store.archive([record("old", profile: "p-0000work")], keepingOpen: [record("a", profile: "p-0000work")],
                          profileID: "p-0000work")

        try store.updateProfile(ProfileRecord(id: "p-0000work", name: "Job", icon: "🚀", color: "#ff6b6b", position: 1))

        XCTAssertEqual(try store.profiles()[1].name, "Job")
        XCTAssertEqual(try store.profiles()[1].icon, "🚀")
        XCTAssertEqual(try store.openTabs(profileID: "p-0000work").map(\.id), ["a"], "UPDATE must not cascade")
        XCTAssertEqual(try store.archivedTabs(profileID: "p-0000work").map(\.id), ["old"])
    }

    func testUpdatingAnUnknownProfileThrows() throws {
        let store = try storeWithTwoProfiles()
        XCTAssertThrowsError(try store.updateProfile(
            ProfileRecord(id: "p-nobody00", name: "X", icon: "⚡", color: "#f5a524", position: 9)
        )) { error in
            XCTAssertEqual(error as? BrowserStoreError, .noSuchProfile("p-nobody00"))
        }
    }

    func testInsertingAnExistingProfileIDThrowsAndKeepsItsTabs() throws {
        let store = try storeWithTwoProfiles()
        try store.replaceOpenTabs(profileID: "p-0000work", with: [record("a", profile: "p-0000work")])
        XCTAssertThrowsError(try store.insertProfile(
            ProfileRecord(id: "p-0000work", name: "Again", icon: "⚡", color: "#f5a524", position: 2)
        ))
        XCTAssertEqual(try store.openTabs(profileID: "p-0000work").map(\.id), ["a"])
    }

    func testDeleteProfileRemovesItsTabsAndSettingsOnly() throws {
        let store = try storeWithTwoProfiles()
        try store.replaceOpenTabs(profileID: "personal", with: [record("mine", profile: "personal")])
        try store.replaceOpenTabs(profileID: "p-0000work", with: [record("a", profile: "p-0000work")])
        try store.archive([record("old", profile: "p-0000work")], keepingOpen: [record("a", profile: "p-0000work")],
                          profileID: "p-0000work")
        try store.setSetting(SettingKey.selectedTab(profileID: "p-0000work"), to: "a")
        try store.setSetting(SettingKey.selectedTab(profileID: "personal"), to: "mine")
        try store.setSetting(SettingKey.currentProfile, to: "p-0000work")

        try store.deleteProfile(id: "p-0000work")

        XCTAssertEqual(try store.profiles().map(\.id), ["personal"])
        XCTAssertEqual(try store.openTabs(profileID: "p-0000work"), [])
        XCTAssertEqual(try store.archivedTabs(profileID: "p-0000work"), [])
        XCTAssertNil(try store.setting(SettingKey.selectedTab(profileID: "p-0000work")))
        XCTAssertNil(try store.setting(SettingKey.currentProfile))
        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["mine"])
        XCTAssertEqual(try store.setting(SettingKey.selectedTab(profileID: "personal")), "mine")
    }

    func testSchemaV2RecolorsTheDefaultAmberFirstProfileOnly() throws {
        let db = try Database(path: ":memory:")
        do {
            // A Plan 2A database: schema 1, the first profile still in its default amber.
            let store = try BrowserStore(database: db)
            _ = try store.profilesCreatingDefault()
            try store.updateProfile(ProfileRecord(id: "personal", name: "Personal", icon: "⚡", color: "#f5a524", position: 0))
            try store.insertProfile(ProfileRecord(id: "p-0000work", name: "Work", icon: "💼", color: "#f5a524", position: 1))
            try db.setUserVersion(1)
        }
        let migrated = try BrowserStore(database: db)
        XCTAssertEqual(try db.userVersion(), 2)
        XCTAssertEqual(try migrated.profiles().map(\.color), ["#00c2ff", "#f5a524"],
                       "only the untouched first profile is recolored; other profiles keep their color")
    }
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd Packages/UsunCore && swift test --filter "DatabaseTests|BrowserStoreTests"`
Expected: compile errors: no `changes`, no `updateProfile`, no `deleteProfile`, no `noSuchProfile`. Once those exist, the schema-v2 test fails until item 3 of Step 3 is done.

- [ ] **Step 3: Implement**

In `Database.swift`, add to the `Database` class:

```swift
    /// How many rows the last INSERT, UPDATE or DELETE changed.
    public var changes: Int {
        Int(sqlite3_changes(handle))
    }
```

In `BrowserStore.swift`, make four changes:

1. Add a case to `BrowserStoreError`, and its description in the `description` switch:

```swift
    /// No profile has this id.
    case noSuchProfile(String)
```
```swift
        case .noSuchProfile(let id):
            return "There is no profile with id \(id)."
```

2. Add right before `migrate()`'s `try database.transaction {`:

```swift
        // Note for future migrations: never rebuild `profiles` (CREATE new, copy, DROP,
        // RENAME) inside this transaction with foreign keys on — DROP TABLE would cascade
        // and delete every tab. Turn them off before BEGIN (PRAGMA foreign_keys = OFF has
        // no effect inside a transaction), run PRAGMA foreign_key_check, then turn them on.
```

3. **Schema v2 (brand recolor):** set `static let schemaVersion = 2`. In `migrate()`, after the `if version < 1 { ... }` block (inside the same transaction), add:

```swift
            if version < 2 {
                // USUN brand: the first profile becomes Astral Blue, unless the user
                // already picked a color (only Plan 2A's untouched default amber changes).
                try database.query(
                    "UPDATE profiles SET color = '#00c2ff' WHERE id = 'personal' AND color = '#f5a524'"
                )
            }
```

The existing `testFreshStoreIsAt...` test (whatever its name) must expect version 2. Rename it if its name says 1.

4. Add these methods in the `// MARK: Profiles` section:

```swift
    /// Changes a profile's name, icon, color or position. Always UPDATE, never
    /// INSERT OR REPLACE: a replace deletes the row first, and ON DELETE CASCADE would
    /// delete all of the profile's tabs.
    public func updateProfile(_ profile: ProfileRecord) throws {
        try database.query(
            "UPDATE profiles SET name = ?, icon = ?, color = ?, position = ? WHERE id = ?",
            [.text(profile.name), .text(profile.icon), .text(profile.color),
             .integer(Int64(profile.position)), .text(profile.id)]
        )
        guard database.changes == 1 else { throw BrowserStoreError.noSuchProfile(profile.id) }
    }

    /// Deletes a profile with its tabs (open and archived, by ON DELETE CASCADE) and its
    /// settings. Its Chromium folder is removed separately, at the next launch
    /// (`AppPaths.orphanProfileFolders`).
    public func deleteProfile(id: String) throws {
        try database.transaction {
            try database.query("DELETE FROM profiles WHERE id = ?", [.text(id)])
            try setSetting(SettingKey.selectedTab(profileID: id), to: nil)
            if try setting(SettingKey.currentProfile) == id {
                try setSetting(SettingKey.currentProfile, to: nil)
            }
        }
    }
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter "DatabaseTests|BrowserStoreTests"`
Expected: 0 failures (6 more tests than before).

- [ ] **Step 5: Commit**

```bash
cd /Users/galt/galt-tools/browser
git add Packages/UsunCore
git commit -m "feat(core): update and delete profiles safely; schema v2 recolors the first profile"
```

---

### Task 3: Folders of deleted profiles

**Files:**
- Modify: `Packages/UsunCore/Sources/UsunCore/AppPaths.swift`
- Test: `Packages/UsunCore/Tests/UsunCoreTests/AppPathsTests.swift`

- [ ] **Step 1: Write the failing tests** (add to `AppPathsTests`)

```swift
    func testOrphanFoldersAreOurFoldersWithoutAProfile() {
        let names = ["Default", "Local State", "personal", "p-1234abcd", "p-deadbeef", "p-../x", "Crashpad"]
        XCTAssertEqual(
            AppPaths.orphanProfileFolders(existingIDs: ["p-1234abcd"], folderNames: names),
            ["p-deadbeef", "personal"]
        )
    }

    func testOrphanFoldersNeverIncludeExistingProfiles() {
        XCTAssertEqual(
            AppPaths.orphanProfileFolders(existingIDs: ["personal", "p-deadbeef"], folderNames: ["personal", "p-deadbeef"]),
            []
        )
    }
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd Packages/UsunCore && swift test --filter AppPathsTests`
Expected: compile error `type 'AppPaths' has no member 'orphanProfileFolders'`.

- [ ] **Step 3: Add to `AppPaths`**

```swift
    /// Folders in `Profiles/` that are ours but belong to no profile any more: left by a
    /// deleted profile (Chromium may keep its files open until it quits, so they are
    /// removed at the next launch). Ours means "personal" (the first profile) or a valid
    /// "p-" id; Chromium's own folders ("Default", caches, "Local State") never match.
    public static func orphanProfileFolders(existingIDs: Set<String>, folderNames: [String]) -> [String] {
        folderNames.filter { name in
            (name == ProfileRecord.firstProfile.id || name.hasPrefix("p-"))
                && isValidProfileID(name)
                && !existingIDs.contains(name)
        }
        .sorted()
    }
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter AppPathsTests`
Expected: 0 failures.

- [ ] **Step 5: Commit**

```bash
cd /Users/galt/galt-tools/browser
git add Packages/UsunCore
git commit -m "feat(core): find the folders of deleted profiles"
```

---

### Task 4: Profile smoke scenarios

**Files:**
- Modify: `Packages/UsunCore/Sources/UsunCore/SmokeConfig.swift`
- Test: `Packages/UsunCore/Tests/UsunCoreTests/SmokeConfigTests.swift`

- [ ] **Step 1: Write the failing test** (add to `SmokeConfigTests`; it uses the existing `full` environment)

```swift
    func testParsesProfileScenarios() throws {
        var env = full
        env["USUN_SMOKE_SCENARIO"] = "profiles-write"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .profilesWrite)
        env["USUN_SMOKE_SCENARIO"] = "profiles-check"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .profilesCheck)
    }
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd Packages/UsunCore && swift test --filter SmokeConfigTests`
Expected: compile error `type 'SmokeConfig.Scenario' has no member 'profilesWrite'`.

- [ ] **Step 3: Add the cases** to `SmokeConfig.Scenario`

```swift
        /// Load `url` in the first profile, set a cookie there, create a second profile,
        /// switch to it and open tab-two.html; pass when that tab's title is `expectedTitle`
        /// and the cookie is in profile 1 only.
        case profilesWrite = "profiles-write"
        /// Run on the data of a profiles-write run: profile 2 is shown with its tab, profile
        /// 1's saved tab is smoke.html, and the cookie survived in profile 1 only; pass when
        /// the shown tab's title is `expectedTitle`.
        case profilesCheck = "profiles-check"
```

Update the `USUN_SMOKE_SCENARIO` list in the struct's doc comment.

- [ ] **Step 4: Run the full suite**

Run: `swift test`
Expected: `Executed 96 tests, with 0 failures`. That is 81 from Plan 2A, plus 6 palette, 1 database, 5 store, 2 paths and 1 smoke config. If the starting count differs, report it; the delta must be +15.

- [ ] **Step 5: Commit**

```bash
cd /Users/galt/galt-tools/browser
git add Packages/UsunCore
git commit -m "feat(core): smoke scenarios for profile isolation"
```

---

### Task 5: Engine — cookies per profile

**Files:**
- Create: `App/Sources/Engine/UBCookie.h`, `App/Sources/Engine/UBCookie.mm`
- Modify: `App/Sources/Engine/UBProfileContext.h`, `App/Sources/Engine/UBProfileContext.mm`, `App/Sources/Engine/UsunBrowser-Bridging-Header.h`

These were checked against the CEF 158 headers:
- `CefRequestContext::GetCookieManager(CefRefPtr<CefCompletionCallback>)`: the callback runs on the UI thread once storage is ready.
- `CefCookieManager::SetCookie(url, const CefCookie&, CefRefPtr<CefSetCookieCallback>)`;
- `VisitUrlCookies(url, includeHttpOnly, CefRefPtr<CefCookieVisitor>)`: the visitor is released when done, possibly without any `Visit` call.
- `FlushStore(CefRefPtr<CefCompletionCallback>)`. Confirm this one in `include/cef_cookie.h`.
- `cef_time_from_doublet`, `cef_time_to_doublet`, `cef_time_to_basetime` and `cef_time_from_basetime`, in `include/internal/cef_time.h`.

The Plan 2B smoke scenarios use this API. Plan 5's importer will also use `setCookie`.

- [ ] **Step 1: Create `UBCookie.h`**

```objc
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// One cookie of a profile.
@interface UBCookie : NSObject

- (instancetype)initWithName:(NSString*)name value:(NSString*)value NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property(nonatomic, copy) NSString* name;
@property(nonatomic, copy) NSString* value;
/// Empty: a host-only cookie for the URL it is set for. ".example.com": that domain
/// and its subdomains.
@property(nonatomic, copy) NSString* domain;
@property(nonatomic, copy) NSString* path;
@property(nonatomic) BOOL secure;
@property(nonatomic) BOOL httpOnly;
/// nil: a session cookie (kept across launches too: persist_session_cookies is on).
@property(nonatomic, copy, nullable) NSDate* expires;

@end

NS_ASSUME_NONNULL_END
```

- [ ] **Step 2: Create `UBCookie.mm`**

```objc
#import "UBCookie.h"

@implementation UBCookie

- (instancetype)initWithName:(NSString*)name value:(NSString*)value {
  if (!(self = [super init])) {
    return nil;
  }
  _name = [name copy];
  _value = [value copy];
  _domain = @"";
  _path = @"/";
  return self;
}

@end
```

- [ ] **Step 3: Add to `UBProfileContext.h`** (inside the `@interface`, before `@end`; add `@class UBCookie;` near the top)

```objc
/// Sets a cookie for `url` (http or https) in this profile. `completion` runs on the
/// main thread with YES if Chromium accepted the cookie.
- (void)setCookie:(UBCookie*)cookie
           forURL:(NSString*)url
       completion:(void (^)(BOOL success))completion;

/// The cookies Chromium would send to `url`, HttpOnly ones included. `completion` runs
/// on the main thread.
- (void)cookiesForURL:(NSString*)url
           completion:(void (^)(NSArray<UBCookie*>* cookies))completion;

/// Writes pending cookie changes to disk now. `completion` runs on the main thread.
- (void)flushCookiesWithCompletion:(void (^)(void))completion;
```

- [ ] **Step 4: Implement in `UBProfileContext.mm`**

Add these imports and includes at the top:

```objc
#import "UBCookie.h"
#import "UBStrings.h"

#include "include/cef_cookie.h"
```

Add this namespace before `@implementation UBProfileContext`:

```objc
namespace {

void OnMain(void (^block)(void)) {
  dispatch_async(dispatch_get_main_queue(), block);
}

/// Runs a block (on the main thread) when CEF reports completion, at most once.
class UBCompletion : public CefCompletionCallback {
 public:
  explicit UBCompletion(void (^block)(void)) : block_(block) {}
  UBCompletion(const UBCompletion&) = delete;
  UBCompletion& operator=(const UBCompletion&) = delete;

  void OnComplete() override {
    void (^block)(void) = block_;
    block_ = nil;
    if (block) OnMain(block);
  }

 private:
  void (^block_)(void);
  IMPLEMENT_REFCOUNTING(UBCompletion);
};

class UBSetCookieCallback : public CefSetCookieCallback {
 public:
  explicit UBSetCookieCallback(void (^block)(BOOL)) : block_(block) {}
  UBSetCookieCallback(const UBSetCookieCallback&) = delete;
  UBSetCookieCallback& operator=(const UBSetCookieCallback&) = delete;

  void OnComplete(bool success) override {
    void (^block)(BOOL) = block_;
    block_ = nil;
    if (block) OnMain(^{ block(success ? YES : NO); });
  }

 private:
  void (^block_)(BOOL);
  IMPLEMENT_REFCOUNTING(UBSetCookieCallback);
};

UBCookie* ToUBCookie(const CefCookie& cookie) {
  UBCookie* result = [[UBCookie alloc] initWithName:ToNSString(CefString(&cookie.name))
                                              value:ToNSString(CefString(&cookie.value))];
  result.domain = ToNSString(CefString(&cookie.domain));
  result.path = ToNSString(CefString(&cookie.path));
  result.secure = cookie.secure != 0;
  result.httpOnly = cookie.httponly != 0;
  if (cookie.has_expires) {
    cef_time_t time;
    double seconds = 0;
    if (cef_time_from_basetime(cookie.expires, &time) && cef_time_to_doublet(&time, &seconds)) {
      result.expires = [NSDate dateWithTimeIntervalSince1970:seconds];
    }
  }
  return result;
}

CefCookie ToCefCookie(UBCookie* cookie) {
  CefCookie result;
  CefString(&result.name) = cookie.name.UTF8String;
  CefString(&result.value) = cookie.value.UTF8String;
  CefString(&result.domain) = cookie.domain.UTF8String;
  CefString(&result.path) = cookie.path.UTF8String;
  result.secure = cookie.secure ? 1 : 0;
  result.httponly = cookie.httpOnly ? 1 : 0;
  if (cookie.expires) {
    cef_time_t time;
    cef_basetime_t base;
    if (cef_time_from_doublet(cookie.expires.timeIntervalSince1970, &time) &&
        cef_time_to_basetime(&time, &base)) {
      result.has_expires = 1;
      result.expires = base;
    }
  }
  return result;
}

/// Collects cookies; CEF releases the visitor when visiting is over (also when there
/// were none), and the destructor then hands the list to the main thread.
class UBCookieVisitor : public CefCookieVisitor {
 public:
  explicit UBCookieVisitor(void (^done)(NSArray<UBCookie*>*))
      : done_(done), cookies_([NSMutableArray array]) {}
  UBCookieVisitor(const UBCookieVisitor&) = delete;
  UBCookieVisitor& operator=(const UBCookieVisitor&) = delete;

  ~UBCookieVisitor() override {
    void (^done)(NSArray<UBCookie*>*) = done_;
    NSArray<UBCookie*>* result = [cookies_ copy];
    if (done) OnMain(^{ done(result); });
  }

  bool Visit(const CefCookie& cookie, int count, int total, bool& deleteCookie) override {
    [cookies_ addObject:ToUBCookie(cookie)];
    return true;
  }

 private:
  void (^done_)(NSArray<UBCookie*>*);
  NSMutableArray<UBCookie*>* cookies_;
  IMPLEMENT_REFCOUNTING(UBCookieVisitor);
};

}  // namespace
```

Add these methods inside `@implementation UBProfileContext`:

```objc
/// Runs `body` on the main thread with the profile's cookie manager once its storage is
/// ready (or with nullptr if there is none). Called at most once.
- (void)withCookieManager:(void (^)(CefRefPtr<CefCookieManager> manager))body {
  __block BOOL called = NO;
  __block CefRefPtr<CefCookieManager> manager;
  void (^once)(void) = ^{
    if (called) return;
    called = YES;
    body(manager);
  };
  manager = _requestContext->GetCookieManager(new UBCompletion(once));
  if (!manager) {
    once();
  }
}

- (void)setCookie:(UBCookie*)cookie
           forURL:(NSString*)url
       completion:(void (^)(BOOL success))completion {
  const CefCookie cefCookie = ToCefCookie(cookie);
  NSString* target = [url copy];
  [self withCookieManager:^(CefRefPtr<CefCookieManager> manager) {
    if (!manager ||
        !manager->SetCookie(target.UTF8String, cefCookie, new UBSetCookieCallback(completion))) {
      completion(NO);
    }
  }];
}

- (void)cookiesForURL:(NSString*)url
           completion:(void (^)(NSArray<UBCookie*>* cookies))completion {
  NSString* target = [url copy];
  [self withCookieManager:^(CefRefPtr<CefCookieManager> manager) {
    if (!manager) {
      completion(@[]);
      return;
    }
    CefRefPtr<UBCookieVisitor> visitor = new UBCookieVisitor(completion);
    manager->VisitUrlCookies(target.UTF8String, true, visitor);
  }];
}

- (void)flushCookiesWithCompletion:(void (^)(void))completion {
  [self withCookieManager:^(CefRefPtr<CefCookieManager> manager) {
    if (!manager || !manager->FlushStore(new UBCompletion(completion))) {
      completion();
    }
  }];
}
```

- [ ] **Step 5: Bridging header.** Add `#import "UBCookie.h"` to `UsunBrowser-Bridging-Header.h`.

- [ ] **Step 6: Build and smoke**

Run: `make build 2>&1 | grep -E "error|warning:" | grep -v appintents; make smoke`
Expected:
- no output from the grep;
- `SMOKE PASS`, since nothing calls the new API yet.

If a CEF signature differs from the header (for example `FlushStore` or `GetCookieManager`), fix the call against `vendor/cef/include`, apply the same fix to this plan's code block, and say so in the task report.

- [ ] **Step 7: Commit**

```bash
git add App/Sources/Engine
git commit -m "feat(engine): read, set and flush cookies per profile"
```

---

### Task 6: USUN brand look

The browser takes on the USUN Brand Identity Guidelines v1.0. Read `docs/brand/usun-brand-guidelines.md` (§03 Color, §04 Typography, §05 Visual language, §08 Software interfaces) and spec §5, which already states the result. This task changes the existing app only. The profile UI in Task 7 is written with these tokens from the start.

**Files:**
- Create: `App/Resources/Fonts/Inter[opsz,wght].ttf`, `App/Resources/Fonts/Sora[wght].ttf`, `App/Resources/Fonts/OFL-Inter.txt`, `App/Resources/Fonts/OFL-Sora.txt`, `App/Resources/Fonts/README.md`
- Modify: `project.yml`, `App/Info.plist`, `App/Sources/Theme.swift`, `App/Sources/SidebarView.swift`, `App/Sources/Panels.swift`, `App/Sources/AboutWindowController.swift`, `App/Sources/BrowserWindowController.swift`, `App/Sources/SmokeRunner.swift`, `TRADEMARKS.md`

- [ ] **Step 1: Fetch the fonts** (SIL Open Font License 1.1; redistribution with the license is allowed). They come from google/fonts at a pinned commit and are checked by SHA-256 before anything else:

```bash
set -euo pipefail
FONTS=App/Resources/Fonts
mkdir -p "$FONTS"
BASE=https://raw.githubusercontent.com/google/fonts/83c62e30d87daa70216dab6b984d00d20d96d585/ofl
fetch() {  # url destination sha256
  curl -fL --proto '=https' -o "$2.tmp" "$1"
  echo "$3  $2.tmp" | shasum -a 256 -c -
  mv "$2.tmp" "$2"
}
fetch "$BASE/inter/Inter%5Bopsz,wght%5D.ttf" "$FONTS/Inter[opsz,wght].ttf" 29160a80ff49ddcab2c97711247e08b1fab27a484a329ce8b813d820dc559031
fetch "$BASE/inter/OFL.txt"                  "$FONTS/OFL-Inter.txt"        5b9321a4298cfeb6b34354164a1c3afc3db114569984c502b9b35d988fd58c57
fetch "$BASE/sora/Sora%5Bwght%5D.ttf"        "$FONTS/Sora[wght].ttf"       84ff7096ae3ec6c8be47d906d1a0ba4de7f2ce78c615275c77301964a316e16c
fetch "$BASE/sora/OFL.txt"                   "$FONTS/OFL-Sora.txt"         ba0b9729c9428ba79a0459ab8ec575791b51509dbec213e383d0316d37fec299
```

Expected: four `... .tmp: OK` lines.

Then create `App/Resources/Fonts/README.md`:

```markdown
# Fonts

The USUN brand typefaces (docs/brand/usun-brand-guidelines.md §04), bundled with the app
and registered through `ATSApplicationFontsPath` in Info.plist.

| File | Family | License | Source |
|---|---|---|---|
| `Inter[opsz,wght].ttf` | Inter (variable) — interface text | SIL OFL 1.1, `OFL-Inter.txt` | google/fonts `ofl/inter` |
| `Sora[wght].ttf` | Sora (variable) — headings | SIL OFL 1.1, `OFL-Sora.txt` | google/fonts `ofl/sora` |

Both from google/fonts commit `83c62e30d87daa70216dab6b984d00d20d96d585`.
SHA-256: Inter `29160a80…9031`, Sora `84ff7096…e16c`.
These fonts are not covered by the app's MIT License; they keep their own license.
```

- [ ] **Step 2: Bundle and register the fonts**
- In `project.yml`, under the `UsunBrowser` target's `sources:`, add the folder as a resource folder, so it is copied as `Contents/Resources/Fonts/`:

```yaml
      - path: App/Resources/Fonts
        type: folder
        buildPhase: resources
```

- In `App/Info.plist`, add:

```xml
	<key>ATSApplicationFontsPath</key><string>Fonts</string>
```

- In `TRADEMARKS.md`, add one line under the list of covered files: `The fonts in App/Resources/Fonts/ keep their own SIL Open Font License (see the OFL files there).`

- [ ] **Step 3: Brand tokens in `Theme.swift`.** Replace the `enum Theme { ... }` block with the following. Keep the `Color(hex:)`, `NSColor(hex:)` and `ProfileBackground` code below it as it is.

```swift
/// USUN brand tokens (docs/brand/usun-brand-guidelines.md, spec §5). Dark surfaces stay
/// dominant: blue and violet are for highlights only, the gradient for selection and
/// primary buttons.
enum Theme {
    static let sidebarWidth: CGFloat = 240
    static let contentInset: CGFloat = 8

    static let background = Color(hex: 0x050816)   // Deep Space
    static let panel = Color(hex: 0x0B1230)        // Midnight Navy
    static let border = Color(hex: 0x1C2547)       // a navy line between the two
    static let foreground = Color(hex: 0xFFFFFF)   // Pure White
    static let muted = Color(hex: 0xA1A9BC)        // Silver Gray
    static let dim = Color(hex: 0x5B6380)          // disabled controls
    static let red = Color(hex: 0xFF6B6B)

    static let astralBlue = Color(hex: 0x00C2FF)
    static let cosmicViolet = Color(hex: 0x6366FF)
    static let nebulaPurple = Color(hex: 0x8B5CF6)
    /// The first profile's color, and the accent where no profile applies.
    static let defaultAccent = astralBlue

    /// The signature gradient (#00C2FF → #6366FF → #8B5CF6). Use sparingly.
    static let signature = LinearGradient(
        colors: [astralBlue, cosmicViolet, nebulaPurple], startPoint: .leading, endPoint: .trailing
    )

    static let nsBackground = NSColor(hex: 0x050816)

    /// Interface text: Inter (bundled). 13 pt is the base size; labels use .medium.
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Inter", size: size).weight(weight)
    }

    /// Headings: Sora (bundled).
    static func display(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .custom("Sora", size: size).weight(weight)
    }
}
```

- [ ] **Step 4: Use the brand fonts.** In `SidebarView.swift`, `Panels.swift` and `AboutWindowController.swift`, replace every `.font(.system(size: N))` or `.font(.system(size: N, weight: W))` applied to **text**:
  - Body and labels (`Text`, `TextField`, tab titles, the address field, "New Tab", "or press ⌘T", About lines) use `Theme.ui(N)` / `Theme.ui(N, W)`.
  - Headings use `Theme.display(N)`: "No tabs open", "This page crashed" and the About window's "Usun Browser".
  - Keep `.system` fonts on `Image(systemName:)` symbols. SF Symbols size and weight themselves from the system font.
  - Keep the About window's italic dedication as `Theme.ui(11.5).italic()`.

  Run `grep -n "font(.system" App/Sources/*.swift` afterwards. Only symbol images should remain.

- [ ] **Step 5: Brand highlights**
- `Panels.swift`, `UsunButtonStyle`: fill with the signature gradient and use white text:

```swift
struct UsunButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.ui(13, .semibold))
            .foregroundColor(Theme.foreground)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(Theme.signature)
                    .opacity(configuration.isPressed ? 0.75 : 1)
            )
    }
}
```

- `SidebarView.swift`, `TabRowView`: the selected row keeps its soft white background (lowered to `0.08`) and gets a thin signature-gradient bar on its leading edge. Replace the row's `.background(...)` with:

```swift
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(isSelected ? 0.08 : (hovering ? 0.05 : 0)))
        )
        .overlay(alignment: .leading) {
            if isSelected {
                Capsule()
                    .fill(Theme.signature)
                    .frame(width: 3)
                    .padding(.vertical, 7)
            }
        }
```

(Order with the existing `.overlay(MiddleClickCatcher(...))`: put this overlay **before** it, so the middle-click catcher stays on top.)

- `BrowserWindowController.swift`: the frame tint stays `ProfileBackground(accent: Theme.defaultAccent)`, which is now Astral Blue over Midnight Navy. Task 7 makes it follow the profile.

- [ ] **Step 6: Smoke check for the fonts.** In `SmokeRunner.swift`'s `finish(ok:)`, add before the `SmokeConfig.Result` and include `fontsOK` in `ok:`:

```swift
        // The brand fonts must be bundled and registered (Task 6).
        let fontsOK = NSFont(name: "Inter", size: 12) != nil && NSFont(name: "Sora", size: 12) != nil
        if !fontsOK {
            NSLog("Usun smoke: the Inter and Sora fonts are not available")
        }
```

(`ok: ok && strays.isEmpty && tabsOK && fontsOK`.) Task 8's rewrite keeps this check.

- [ ] **Step 7: Build, check the bundle, run the smoke tests**

Run:
```bash
make build 2>&1 | grep -E "error|warning:" | grep -v appintents
ls "build/DerivedData/Build/Products/Debug/Usun Browser.app/Contents/Resources/Fonts"
plutil -extract ATSApplicationFontsPath raw "build/DerivedData/Build/Products/Debug/Usun Browser.app/Contents/Info.plist"
make smoke
```
Expected:
- no build output;
- the four font files plus the README are listed;
- `Fonts`;
- `SMOKE PASS` for all four existing runs, which now also proves that Inter and Sora are registered.

If `NSFont(name: "Inter", ...)` is nil although the files are bundled, check the family name the variable fonts register under with `fc-scan` or `mdls -name com_apple_ats_name_family`, or by logging `NSFontManager.shared.availableFontFamilies`. If it is not "Inter" or "Sora", use the real family name in `Theme` and in the check.

- [ ] **Step 8: Commit**

```bash
git add App/Resources/Fonts project.yml App/Info.plist App/Sources TRADEMARKS.md
git commit -m "feat(brand): USUN colors, Inter and Sora, signature-gradient highlights"
```

---

### Task 7: App — profiles in windows

This task changes the app's Swift layer in one go: the profile manager, the window session, the views, the editor, the controller, the delegate and the menu. Write all the files, then build (Step 11).

**Files:**
- Create: `App/Sources/ProfileManager.swift`, `App/Sources/WindowSession.swift`, `App/Sources/SessionViews.swift`, `App/Sources/ProfileEditor.swift`
- Modify: `App/Sources/WindowState.swift`, `App/Sources/SidebarView.swift`, `App/Sources/Theme.swift`, `App/Sources/MainMenu.swift`
- Rewrite: `App/Sources/BrowserWindowController.swift`, `App/Sources/AppDelegate.swift`

- [ ] **Step 1: `Theme.swift`.** Add after the `extension Color { init(hex:) }` block:

```swift
extension Color {
    /// A profile's "#rrggbb" color (Astral Blue if it can't be read).
    init(profileHex: String) {
        self.init(hex: ProfilePalette.rgb(fromHex: profileHex) ?? 0x00C2FF)
    }
}
```

and add `import UsunCore` at the top of `Theme.swift` (if Task 6 didn't already).

- [ ] **Step 2: `WindowState.swift`.** Add after `shutDown()`:

```swift
    /// The profile was deleted: close every tab without saving anything. The state is
    /// dead afterwards.
    func discard() {
        saveWork?.cancel()
        saveWork = nil
        isShuttingDown = true
        archiveTimer?.invalidate()
        archiveTimer = nil
        onSelectionChange = nil
        for model in models.values {
            model.onClosed = nil
            model.tab?.close()
        }
    }
```

- [ ] **Step 3: Create `ProfileManager.swift`**

```swift
import AppKit
import UsunCore

/// The profiles (from the store) and their Chromium request contexts; one per app.
/// A profile's context is created the first time a window shows it, then kept until quit.
final class ProfileManager: ObservableObject {
    @Published private(set) var profiles: [ProfileRecord]
    let store: BrowserStore
    private let paths: AppPaths
    private var contexts: [String: UBProfileContext] = [:]

    init(store: BrowserStore, paths: AppPaths) throws {
        self.store = store
        self.paths = paths
        profiles = try store.profilesCreatingDefault()
    }

    func profile(_ id: String) -> ProfileRecord? {
        profiles.first { $0.id == id }
    }

    /// The profile the main window showed last, else the first one.
    var lastUsedProfileID: String {
        if let id = (try? store.setting(SettingKey.currentProfile)) ?? nil, profile(id) != nil {
            return id
        }
        return profiles[0].id
    }

    func rememberCurrentProfile(_ id: String) {
        do {
            try store.setSetting(SettingKey.currentProfile, to: id)
        } catch {
            NSLog("Usun: could not remember the current profile: %@", "\(error)")
        }
    }

    /// The profile's Chromium request context (its own cookies, storage and logins),
    /// created on first use. nil if CEF can't create it: callers must never fall back
    /// to an in-memory profile.
    func context(for id: String) -> UBProfileContext? {
        if let context = contexts[id] { return context }
        guard profile(id) != nil,
              let context = UBProfileContext(cachePath: paths.profileDirectory(id: id).path)
        else { return nil }
        contexts[id] = context
        return context
    }

    /// Adds a profile at the end of the list.
    @discardableResult
    func create(name: String, icon: String, color: String) throws -> ProfileRecord {
        let record = ProfileRecord(
            id: ProfileRecord.newID(), name: name, icon: icon, color: color,
            position: (profiles.map(\.position).max() ?? -1) + 1
        )
        try store.insertProfile(record)
        profiles.append(record)
        return record
    }

    func update(_ record: ProfileRecord) throws {
        try store.updateProfile(record)
        if let index = profiles.firstIndex(where: { $0.id == record.id }) {
            profiles[index] = record
        }
    }

    /// Deletes a profile with its tabs and settings. Windows must have closed its tabs
    /// first. Its folder is removed at the next launch (`removeOrphanFolders`), once
    /// Chromium has let go of its files. The last profile can't be deleted.
    func delete(_ id: String) throws {
        precondition(profiles.count > 1, "the last profile can't be deleted")
        try store.deleteProfile(id: id)
        profiles.removeAll { $0.id == id }
        contexts[id] = nil
    }

    /// Removes the folders of deleted profiles. Call at launch, before any context exists.
    func removeOrphanFolders() {
        let files = FileManager.default
        let names = (try? files.contentsOfDirectory(atPath: paths.profilesDirectory.path)) ?? []
        for name in AppPaths.orphanProfileFolders(existingIDs: Set(profiles.map(\.id)), folderNames: names) {
            do {
                try files.removeItem(at: paths.profilesDirectory.appendingPathComponent(name, isDirectory: true))
            } catch {
                NSLog("Usun: could not remove the folder of a deleted profile %@: %@", name, "\(error)")
            }
        }
    }

    /// Drops every request context. Called before CEF shuts down.
    func tearDown() {
        contexts.removeAll()
    }
}
```

- [ ] **Step 4: Create `WindowSession.swift`**

```swift
import AppKit
import SwiftUI
import UsunCore

/// One window's profiles. Each profile the window has shown has its own WindowState (its
/// tabs), created on the first switch to it; profiles in the background keep their tabs
/// running, as Usun Terminal's sessions do. The main window (`isSaved`) saves every
/// profile's tabs and remembers which profile it shows; extra windows save nothing.
final class WindowSession: ObservableObject {
    let profiles: ProfileManager
    let resolver: AddressResolver
    let isSaved: Bool

    @Published private(set) var current: WindowState
    /// Where the next profile's sidebar slides in from (trailing: a later profile).
    @Published private(set) var slideEdge: Edge = .trailing
    private(set) var states: [String: WindowState] = [:]

    /// The shown profile changed: the window rebinds to `current`.
    var onSwitch: ((WindowState) -> Void)?
    /// A profile's saved tabs couldn't be read (message, detail).
    private let onWarning: ((String, String) -> Void)?

    /// nil if the profile's Chromium context can't be created.
    init?(
        profiles: ProfileManager,
        resolver: AddressResolver,
        isSaved: Bool,
        profileID: String,
        onWarning: ((String, String) -> Void)? = nil
    ) {
        guard let first = Self.makeState(
            profileID: profileID, profiles: profiles, resolver: resolver, isSaved: isSaved, onWarning: onWarning
        ) else { return nil }
        self.profiles = profiles
        self.resolver = resolver
        self.isSaved = isSaved
        self.onWarning = onWarning
        current = first
        states[profileID] = first
    }

    /// The shown profile's current record (name, icon and color change while it's shown).
    var currentProfile: ProfileRecord {
        profiles.profile(current.profileRecord.id) ?? current.profileRecord
    }

    /// Every tab of every profile in this window (to close them with the window).
    var allModels: [TabViewModel] {
        states.values.flatMap { Array($0.models.values) }
    }

    /// Shows the first profile once the window is bound: its restored tabs, or `startURL`
    /// (smoke tests), or one new tab ready for typing.
    func showFirstProfile(startURL: URL? = nil) {
        activate(current, startURL: startURL)
    }

    /// Shows `profileID`'s tabs. The first time, its state is created (restored in the main
    /// window). Returns false if the profile's context can't be created.
    @discardableResult
    func switchTo(_ profileID: String) -> Bool {
        let previous = current
        guard profileID != previous.profileRecord.id, !previous.isShuttingDown else { return true }
        var created = false
        let next: WindowState
        if let existing = states[profileID] {
            next = existing
        } else {
            guard let made = Self.makeState(
                profileID: profileID, profiles: profiles, resolver: resolver, isSaved: isSaved, onWarning: onWarning
            ) else { return false }
            states[profileID] = made
            next = made
            created = true
        }
        let order = profiles.profiles.map(\.id)
        let from = order.firstIndex(of: previous.profileRecord.id) ?? 0
        let to = order.firstIndex(of: profileID) ?? 0
        slideEdge = to >= from ? .trailing : .leading
        next.sidebarVisible = previous.sidebarVisible
        current = next
        onSwitch?(next)
        if created {
            activate(next)
        }
        if isSaved {
            profiles.rememberCurrentProfile(profileID)
        }
        return true
    }

    /// The profile `offset` places from the shown one, wrapping (nil with one profile).
    func profileID(offset: Int) -> String? {
        let ids = profiles.profiles.map(\.id)
        guard ids.count > 1, let index = ids.firstIndex(of: current.profileRecord.id) else { return nil }
        return ids[((index + offset) % ids.count + ids.count) % ids.count]
    }

    /// The profile was deleted: its tabs close without saving. If it was shown, the window
    /// switches to the first other profile first.
    func removeProfile(_ id: String) {
        if current.profileRecord.id == id, let other = profiles.profiles.first(where: { $0.id != id }) {
            switchTo(other.id)
        }
        states.removeValue(forKey: id)?.discard()
    }

    /// Saves every profile's tabs and freezes them (window closing or app quitting).
    func shutDown() {
        for state in states.values {
            state.shutDown()
        }
    }

    // MARK: Private

    private func activate(_ state: WindowState, startURL: URL? = nil) {
        state.showInitialTab()
        if let startURL {
            state.newTab(url: startURL)
        } else if state.list.isEmpty {
            state.newTabForTyping()
        }
        state.startArchiving()
    }

    private static func makeState(
        profileID: String,
        profiles: ProfileManager,
        resolver: AddressResolver,
        isSaved: Bool,
        onWarning: ((String, String) -> Void)?
    ) -> WindowState? {
        guard let record = profiles.profile(profileID), let context = profiles.context(for: profileID) else {
            return nil
        }
        guard isSaved else {
            return WindowState(profileRecord: record, profile: context, store: nil, resolver: resolver)
        }
        let store = profiles.store
        do {
            let restored = try store.openTabs(profileID: profileID)
            // Only a preference: a failed read just selects the first tab.
            let selected = (try? store.setting(SettingKey.selectedTab(profileID: profileID))) ?? nil
            return WindowState(
                profileRecord: record, profile: context, store: store, resolver: resolver,
                restoredTabs: restored, selectedID: selected
            )
        } catch {
            // Never overwrite a session we couldn't read: this profile's tabs aren't saved now.
            NSLog("Usun: could not read the saved tabs of %@: %@", profileID, "\(error)")
            onWarning?(
                "The saved tabs of “\(record.name)” could not be read; they are left untouched",
                "Tabs you open in this profile won't be saved.\n\(error)"
            )
            return WindowState(profileRecord: record, profile: context, store: nil, resolver: resolver)
        }
    }
}
```

- [ ] **Step 5: Create `SessionViews.swift`**

```swift
import SwiftUI
import UsunCore

/// The window frame, tinted with the shown profile's color (the tint fades on a switch).
struct SessionBackground: View {
    @ObservedObject var session: WindowSession
    @ObservedObject var profiles: ProfileManager

    var body: some View {
        ProfileBackground(accent: Color(profileHex: session.currentProfile.color))
            .animation(.easeInOut(duration: 0.3), value: session.currentProfile.color)
    }
}

/// A window's sidebar: the shown profile's tabs (sliding in from the side on a switch)
/// above the row of profile icons. It has its own tinted background so it can also slide
/// out over the page while the sidebar is hidden.
struct SessionSidebar: View {
    @ObservedObject var session: WindowSession
    @ObservedObject var profiles: ProfileManager
    let onNewProfile: () -> Void
    let onEditProfile: (String) -> Void
    let onDeleteProfile: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                SidebarView(
                    state: session.current,
                    profile: session.currentProfile,
                    onEditProfile: { onEditProfile(session.current.profileRecord.id) }
                )
                .id(session.current.profileRecord.id)
                .transition(.push(from: session.slideEdge))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            ProfileBar(
                profiles: profiles,
                currentID: session.current.profileRecord.id,
                onSelect: { id in
                    withAnimation(.easeInOut(duration: 0.25)) { _ = session.switchTo(id) }
                },
                onNew: onNewProfile,
                onEdit: onEditProfile,
                onDelete: onDeleteProfile
            )
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .background(ProfileBackground(accent: Color(profileHex: session.currentProfile.color)))
    }
}

/// Profile icons at the bottom of the sidebar, as in Usun Terminal: click to switch,
/// right-click to edit or delete, + for a new profile.
struct ProfileBar: View {
    @ObservedObject var profiles: ProfileManager
    let currentID: String
    let onSelect: (String) -> Void
    let onNew: () -> Void
    let onEdit: (String) -> Void
    let onDelete: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(profiles.profiles.enumerated()), id: \.element.id) { index, profile in
                        ProfileButton(
                            profile: profile,
                            number: index + 1,
                            isCurrent: profile.id == currentID,
                            canDelete: profiles.profiles.count > 1,
                            onSelect: { onSelect(profile.id) },
                            onEdit: { onEdit(profile.id) },
                            onDelete: { onDelete(profile.id) }
                        )
                    }
                }
                .padding(.vertical, 2)
            }
            Button(action: onNew) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundColor(Theme.muted)
            .help("New Profile (⌘⇧N)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }
}

private struct ProfileButton: View {
    let profile: ProfileRecord
    let number: Int
    let isCurrent: Bool
    let canDelete: Bool
    let onSelect: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false

    var body: some View {
        let color = Color(profileHex: profile.color)
        Text(profile.icon)
            .font(.system(size: 15))
            .frame(width: 28, height: 28)
            .background(Circle().fill(color.opacity(isCurrent ? 0.30 : (hovering ? 0.18 : 0.10))))
            .overlay(Circle().stroke(color, lineWidth: isCurrent ? 1.5 : 0))
            .contentShape(Circle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: onSelect)
            .help(number <= 9 ? "\(profile.name) (⌥⌘\(number))" : profile.name)
            .contextMenu {
                Button("Edit Profile…", action: onEdit)
                Button("Delete Profile…", action: onDelete).disabled(!canDelete)
            }
    }
}
```

- [ ] **Step 6: Create `ProfileEditor.swift`**

```swift
import SwiftUI
import UsunCore

/// The New / Edit Profile sheet: name, emoji icon, color, and Delete for an existing one.
struct ProfileEditorView: View {
    let title: String
    let canDelete: Bool
    let onSave: (_ name: String, _ icon: String, _ color: String) -> Void
    let onCancel: () -> Void
    let onDelete: () -> Void
    @State var name: String
    @State var icon: String
    @State var color: String

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(Theme.display(15))

            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .font(Theme.ui(13))

            Text("Icon")
                .font(Theme.ui(12, .medium))
                .foregroundColor(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 6), count: 8), alignment: .leading, spacing: 6) {
                ForEach(ProfilePalette.icons, id: \.self) { candidate in
                    Button {
                        icon = candidate
                    } label: {
                        Text(candidate)
                            .font(.system(size: 17))
                            .frame(width: 32, height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: 7)
                                    .fill(Color.primary.opacity(icon == candidate ? 0.15 : 0.04))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .stroke(Color(profileHex: color), lineWidth: icon == candidate ? 1.5 : 0)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Text("Color")
                .font(Theme.ui(12, .medium))
                .foregroundColor(.secondary)
            HStack(spacing: 10) {
                ForEach(ProfilePalette.colors, id: \.self) { candidate in
                    Button {
                        color = candidate
                    } label: {
                        Circle()
                            .fill(Color(profileHex: candidate))
                            .frame(width: 22, height: 22)
                            .overlay(
                                Circle()
                                    .stroke(Color.primary, lineWidth: color.lowercased() == candidate ? 2 : 0)
                                    .padding(-3)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack {
                if canDelete {
                    Button("Delete Profile…", role: .destructive, action: onDelete)
                }
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save") { onSave(trimmedName, icon, color) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedName.isEmpty)
            }
            .padding(.top, 6)
        }
        .padding(20)
        .frame(width: 380)
    }
}
```

- [ ] **Step 7: `SidebarView.swift`.** Make four changes:

1. Add two properties after `@ObservedObject var state: WindowState`:

```swift
    /// The shown profile (its current name, icon and color).
    let profile: ProfileRecord
    let onEditProfile: () -> Void
```

2. Right after the nav-button `HStack { ... }.frame(height: 30)` and before the address `TextField`, insert:

```swift
            ProfileTitleRow(profile: profile, onEdit: onEditProfile)
```

3. Replace the `.onAppear { ... }` block with this. The sidebar is recreated on each profile switch, so an old ⌘T request must not refocus the field; focus it only when the shown tab is blank, which is what a person wants to type into.

```swift
        .onAppear {
            syncAddress()
            if state.selected?.url == "about:blank" { addressFocused = true }
        }
```

4. Add this view to the file, next to `NavButton`:

```swift
/// The profile's icon and name above the address field, with an edit button (⌘,).
private struct ProfileTitleRow: View {
    let profile: ProfileRecord
    let onEdit: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Text(profile.icon)
                .font(.system(size: 15))
            Text(profile.name)
                .font(Theme.ui(13, .semibold))
                .foregroundColor(Theme.foreground)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button(action: onEdit) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12))
                    .frame(width: 24, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.white.opacity(hovering ? 0.08 : 0))
                    )
            }
            .buttonStyle(.plain)
            .foregroundColor(Theme.muted)
            .help("Edit Profile (⌘,)")
            .onHover { hovering = $0 }
        }
        .padding(.horizontal, 6)
    }
}
```

- [ ] **Step 8: `MainMenu.swift`.** Add a Profile menu between the "Tab" menu and the "Window" menu:

```swift
        let profile = submenu(in: main, title: "Profile")
        profile.addItem(item("New Profile…", #selector(AppDelegate.usunNewProfile(_:)), "n", [.command, .shift]))
        profile.addItem(item("Edit Profile…", #selector(AppDelegate.usunEditProfile(_:)), ","))
        profile.addItem(item("Delete Profile…", #selector(AppDelegate.usunDeleteProfile(_:)), ""))
        profile.addItem(.separator())
        let down = String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))
        let up = String(Character(UnicodeScalar(NSUpArrowFunctionKey)!))
        profile.addItem(item("Next Profile", #selector(BrowserWindowController.usunNextProfile(_:)), down, [.command, .option]))
        profile.addItem(item("Previous Profile", #selector(BrowserWindowController.usunPreviousProfile(_:)), up, [.command, .option]))
        for number in 1...9 {
            let select = item("Switch to Profile \(number)",
                              #selector(BrowserWindowController.usunSelectProfileNumber(_:)), "\(number)", [.command, .option])
            select.tag = number
            profile.addItem(hidden(select))
        }
```

Also update the doc comment at the top of `MainMenu` to mention the Profile shortcuts: ⌘⇧N, ⌘, ⌥⌘1–9 and ⌥⌘↑/↓, which are Usun Terminal's.

- [ ] **Step 9: Replace `BrowserWindowController.swift`**

```swift
import AppKit
import Combine
import SwiftUI
import UsunCore

/// One browser window: frame tinted in the shown profile's color, the sidebar (tabs and
/// profile icons) on the left and the selected tab's web view inset on the right (or the
/// "no tabs" / "page crashed" panels). It shows its session's current profile and
/// rebinds on every switch.
final class BrowserWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    let session: WindowSession
    /// The shown profile's tabs (menu actions act on these).
    var state: WindowState { session.current }

    var onClose: (() -> Void)?
    var onNewProfile: (() -> Void)?
    var onEditProfile: ((String) -> Void)?
    var onDeleteProfile: ((String) -> Void)?

    private static let autosaveName = "UsunBrowserWindow"
    private let webContainer = NSView()
    private let emptyPanel: NSHostingView<EmptyTabsPanel>
    private let crashPanel: NSHostingView<CrashedTabPanel>
    private let revealEdge = EdgeHoverView()
    private let sidebarHover = HoverTracker()
    private var sidebarHost: NSView?
    private var sidebarWidth: NSLayoutConstraint?
    private var webLeading: NSLayoutConstraint?
    private var crashSink: AnyCancellable?
    private var titleSink: AnyCancellable?
    private var sidebarSink: AnyCancellable?
    private weak var boundState: WindowState?
    private var swipeMonitor: Any?
    private var swipeDistance: CGFloat = 0
    private var sidebarRevealedOverPage = false

    init(session: WindowSession) {
        self.session = session
        emptyPanel = NSHostingView(rootView: EmptyTabsPanel { [weak session] in
            session?.current.newTabForTyping()
        })
        crashPanel = NSHostingView(rootView: CrashedTabPanel { [weak session] in
            session?.current.selected?.tab?.reload()
        })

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

        if session.isSaved {
            // The main window remembers its size and place.
            window.setFrameAutosaveName(Self.autosaveName)
            if !window.setFrameUsingName(Self.autosaveName) { window.center() }
        } else if let key = NSApp.keyWindow {
            // Extra windows cascade from the current one.
            window.setFrameTopLeftPoint(NSPoint(x: key.frame.minX + 24, y: key.frame.maxY - 24))
        } else {
            window.center()
        }

        session.onSwitch = { [weak self] state in self?.bind(state) }
        bind(session.current)
        swipeMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.handleScroll(event) ?? event
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    private func makeContent() -> NSView {
        let root = NSView()
        let background = NSHostingView(rootView: SessionBackground(session: session, profiles: session.profiles))
        let sidebar = NSHostingView(rootView: SessionSidebar(
            session: session,
            profiles: session.profiles,
            onNewProfile: { [weak self] in self?.onNewProfile?() },
            onEditProfile: { [weak self] id in self?.onEditProfile?(id) },
            onDeleteProfile: { [weak self] id in self?.onDeleteProfile?(id) }
        ))
        sidebar.sizingOptions = []  // the width constraint decides (0 when hidden)
        sidebar.wantsLayer = true
        sidebar.layer?.masksToBounds = true
        sidebarHost = sidebar
        sidebarHover.onExit = { [weak self] in self?.hideSidebarOverPage() }
        sidebar.addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: sidebarHover, userInfo: nil
        ))

        revealEdge.onEnter = { [weak self] in self?.revealSidebarOverPage() }
        revealEdge.isHidden = true

        webContainer.wantsLayer = true
        webContainer.layer?.cornerRadius = 8
        webContainer.layer?.masksToBounds = true

        // Order matters: the sidebar sits above the page so it can slide out over it.
        for view in [background, webContainer, sidebar, revealEdge] {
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
        // The page starts after the sidebar; with the sidebar hidden it keeps the inset.
        let leading = webContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Theme.sidebarWidth)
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

            revealEdge.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            revealEdge.topAnchor.constraint(equalTo: root.topAnchor),
            revealEdge.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            revealEdge.widthAnchor.constraint(equalToConstant: 6),

            leading,
            webContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -inset),
            webContainer.topAnchor.constraint(equalTo: root.topAnchor, constant: inset),
            webContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -inset),
        ])
        return root
    }

    /// Shows `state`'s tabs: its selected tab now, and every later selection change.
    private func bind(_ state: WindowState) {
        if let old = boundState, old !== state {
            old.onSelectionChange = nil
        }
        boundState = state
        state.onSelectionChange = { [weak self] model in self?.show(model) }
        sidebarSink = state.$sidebarVisible.dropFirst().removeDuplicates().sink { [weak self] visible in
            self?.setSidebar(visible: visible)
        }
        show(state.selected)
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

    // MARK: Sidebar

    private func setSidebar(visible: Bool) {
        sidebarRevealedOverPage = false
        revealEdge.isHidden = visible
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            sidebarWidth?.animator().constant = visible ? Theme.sidebarWidth : 0
            webLeading?.animator().constant = visible ? Theme.sidebarWidth : Theme.contentInset
        }
    }

    /// The pointer reached the left edge while the sidebar is hidden: slide it out over
    /// the page (the page doesn't move).
    private func revealSidebarOverPage() {
        guard !state.sidebarVisible, !sidebarRevealedOverPage else { return }
        sidebarRevealedOverPage = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            sidebarWidth?.animator().constant = Theme.sidebarWidth
        }
    }

    /// The pointer left the slid-out sidebar: slide it back.
    private func hideSidebarOverPage() {
        guard sidebarRevealedOverPage, !state.sidebarVisible else { return }
        sidebarRevealedOverPage = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            sidebarWidth?.animator().constant = 0
        }
    }

    // MARK: Profiles

    private func switchProfile(to id: String) {
        withAnimation(.easeInOut(duration: 0.25)) {
            _ = session.switchTo(id)
        }
    }

    /// A two-finger horizontal swipe on the sidebar switches profile: fingers moving left
    /// show the next profile, right the previous one. Mostly-horizontal trackpad scrolls on
    /// the sidebar are taken; everything else passes on.
    private func handleScroll(_ event: NSEvent) -> NSEvent? {
        guard event.window === window, event.hasPreciseScrollingDeltas, let sidebarHost,
              sidebarHost.frame.width > 0,
              sidebarHost.bounds.contains(sidebarHost.convert(event.locationInWindow, from: nil))
        else { return event }
        // Movement of the fingers, whatever the "natural scrolling" setting is.
        let fingers = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
        switch event.phase {
        case .began:
            swipeDistance = 0
        case .changed:
            swipeDistance += fingers
        case .ended:
            if abs(swipeDistance) > 50, let id = session.profileID(offset: swipeDistance < 0 ? 1 : -1) {
                switchProfile(to: id)
            }
            swipeDistance = 0
        case .cancelled:
            swipeDistance = 0
        default:
            break
        }
        let horizontal = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        return horizontal ? nil : event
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

    @objc func usunNextProfile(_ sender: Any?) {
        if let id = session.profileID(offset: 1) { switchProfile(to: id) }
    }

    @objc func usunPreviousProfile(_ sender: Any?) {
        if let id = session.profileID(offset: -1) { switchProfile(to: id) }
    }

    @objc func usunSelectProfileNumber(_ sender: NSMenuItem) {
        let profiles = session.profiles.profiles
        guard (1...profiles.count).contains(sender.tag) else { return }
        switchProfile(to: profiles[sender.tag - 1].id)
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
        case #selector(usunNextProfile(_:)), #selector(usunPreviousProfile(_:)):
            return session.profiles.profiles.count > 1
        case #selector(usunSelectProfileNumber(_:)):
            return item.tag <= session.profiles.profiles.count
        default:
            return true
        }
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        if let swipeMonitor {
            NSEvent.removeMonitor(swipeMonitor)
            self.swipeMonitor = nil
        }
        // Save first: the browsers closing below must not change the saved tabs.
        session.shutDown()
        for model in session.allModels {
            model.tab?.close()
        }
        // Let AppKit finish closing before the owner drops this controller.
        DispatchQueue.main.async { [weak self] in
            self?.onClose?()
        }
    }
}

/// A thin strip at the window's left edge. When the sidebar is hidden, the pointer
/// touching it slides the sidebar out. It never takes clicks from the page.
final class EdgeHoverView: NSView {
    var onEnter: (() -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        addTrackingArea(NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        onEnter?()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

/// Owner of the sidebar's tracking area: tells when the pointer leaves the sidebar.
final class HoverTracker: NSObject {
    var onExit: (() -> Void)?

    @objc func mouseEntered(with event: NSEvent) {}

    @objc func mouseExited(with event: NSEvent) {
        onExit?()
    }
}
```

- [ ] **Step 10: Replace `AppDelegate.swift`**

```swift
import AppKit
import SwiftUI
import UsunCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let paths: AppPaths
    private let resolver = AddressResolver(searchEngine: .google)
    private var profileManager: ProfileManager?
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
        let profiles: ProfileManager
        do {
            opened = try BrowserStore.open(at: paths.database)
            profiles = try ProfileManager(store: opened.store, paths: paths)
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
        // Folders of profiles deleted last time (Chromium had them open then).
        profiles.removeOrphanFolders()
        profileManager = profiles

        let smoke = SmokeConfig(environment: ProcessInfo.processInfo.environment)
        let restoring = smoke?.scenario == .sessionCheck || smoke?.scenario == .profilesCheck
        guard let controller = openMainWindow(startURL: restoring ? nil : smoke?.url) else { return }
        NSApp.activate(ignoringOtherApps: true)

        if let backup = opened.backup {
            showWarning(
                "Your saved tabs could not be read",
                detail: "They were reset. The damaged file was kept as \(backup.lastPathComponent)\n"
                    + "in \(backup.deletingLastPathComponent().path)."
            )
        }
        if let smoke {
            let runner = SmokeRunner(config: smoke, session: controller.session, window: controller.window)
            smokeRunner = runner
            runner.start()
        }
    }

    /// Opens the window whose tabs (of every profile) are saved and restored, on the
    /// profile it showed last. `startURL` opens as a new tab (smoke tests).
    @discardableResult
    private func openMainWindow(startURL: URL? = nil) -> BrowserWindowController? {
        guard let profiles = profileManager else { return nil }
        let id = profiles.lastUsedProfileID
        guard let session = WindowSession(
            profiles: profiles, resolver: resolver, isSaved: true, profileID: id,
            onWarning: { [weak self] message, detail in self?.showWarning(message, detail: detail) }
        ) else {
            // Never fall back to an in-memory profile: the user would lose everything they do.
            showFatalAlert(
                "Usun Browser could not open your profile",
                detail: "The profile folder could not be opened:\n\(paths.profileDirectory(id: id).path)"
            )
            return nil
        }
        let controller = show(session)
        session.showFirstProfile(startURL: startURL)
        if let tab = session.current.selected?.tab, tab.isClosed {
            // CEF could not create the browser: the window would stay blank forever.
            showFatalAlert(
                "Usun Browser could not open a browser tab",
                detail: "Chromium could not create a browser. See the log for details:\n\(paths.cefLog.path)"
            )
            return nil
        }
        return controller
    }

    @discardableResult
    private func show(_ session: WindowSession) -> BrowserWindowController {
        let controller = BrowserWindowController(session: session)
        controller.onClose = { [weak self, weak controller] in
            self?.windowControllers.removeAll { $0 === controller }
        }
        controller.onNewProfile = { [weak self, weak controller] in
            guard let self, let controller else { return }
            self.presentProfileEditor(editing: nil, on: controller)
        }
        controller.onEditProfile = { [weak self, weak controller] id in
            guard let self, let controller, let record = self.profileManager?.profile(id) else { return }
            self.presentProfileEditor(editing: record, on: controller)
        }
        controller.onDeleteProfile = { [weak self, weak controller] id in
            self?.confirmDeleteProfile(id, in: controller)
        }
        windowControllers.append(controller)
        controller.showWindow(nil)
        return controller
    }

    /// The window the user is working in (the main one if none is key).
    private var keyController: BrowserWindowController? {
        (NSApp.keyWindow?.windowController as? BrowserWindowController) ?? windowControllers.first
    }

    /// ⌘N: brings back the main window (with its saved tabs) if it was closed; otherwise
    /// opens an extra window on the current profile with one new tab (not saved).
    @objc func usunNewWindow(_ sender: Any?) {
        guard let profiles = profileManager, !UBEngine.isQuitting else { return }
        if !windowControllers.contains(where: { $0.session.isSaved }) {
            openMainWindow()
            return
        }
        let id = keyController?.session.current.profileRecord.id ?? profiles.lastUsedProfileID
        guard let session = WindowSession(profiles: profiles, resolver: resolver, isSaved: false, profileID: id) else {
            return
        }
        show(session)
        session.showFirstProfile()
    }

    // MARK: Profiles

    @objc func usunNewProfile(_ sender: Any?) {
        if let controller = keyController { presentProfileEditor(editing: nil, on: controller) }
    }

    @objc func usunEditProfile(_ sender: Any?) {
        guard let controller = keyController,
              let record = profileManager?.profile(controller.session.current.profileRecord.id) else { return }
        presentProfileEditor(editing: record, on: controller)
    }

    @objc func usunDeleteProfile(_ sender: Any?) {
        guard let controller = keyController else { return }
        confirmDeleteProfile(controller.session.current.profileRecord.id, in: controller)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(usunNewProfile(_:)), #selector(usunEditProfile(_:)):
            return keyController?.window?.attachedSheet == nil
        case #selector(usunDeleteProfile(_:)):
            return keyController?.window?.attachedSheet == nil && (profileManager?.profiles.count ?? 0) > 1
        default:
            return true
        }
    }

    /// Shows the New / Edit Profile sheet on the controller's window (`record` nil: new).
    private func presentProfileEditor(editing record: ProfileRecord?, on controller: BrowserWindowController) {
        guard let profiles = profileManager, let window = controller.window, window.attachedSheet == nil else { return }
        let suggestion = ProfilePalette.suggestion(existing: profiles.profiles)
        let sheet = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        let close: () -> Void = { [weak window, weak sheet] in
            if let window, let sheet { window.endSheet(sheet) }
        }
        let editor = ProfileEditorView(
            title: record == nil ? "New Profile" : "Edit Profile",
            canDelete: record != nil && profiles.profiles.count > 1,
            onSave: { [weak self, weak controller] name, icon, color in
                close()
                self?.saveProfile(record, name: name, icon: icon, color: color, in: controller)
            },
            onCancel: close,
            onDelete: { [weak self, weak controller] in
                close()
                if let record { self?.confirmDeleteProfile(record.id, in: controller) }
            },
            name: record?.name ?? "Profile \(profiles.profiles.count + 1)",
            icon: record?.icon ?? suggestion.icon,
            color: record?.color ?? suggestion.color
        )
        sheet.contentViewController = NSHostingController(rootView: editor)
        window.beginSheet(sheet)
    }

    private func saveProfile(
        _ record: ProfileRecord?, name: String, icon: String, color: String, in controller: BrowserWindowController?
    ) {
        guard let profiles = profileManager else { return }
        do {
            if var record {
                record.name = name
                record.icon = icon
                record.color = color
                try profiles.update(record)
            } else {
                let created = try profiles.create(name: name, icon: icon, color: color)
                withAnimation(.easeInOut(duration: 0.25)) {
                    _ = controller?.session.switchTo(created.id)
                }
            }
        } catch {
            showWarning("The profile could not be saved", detail: "\(error)")
        }
    }

    private func confirmDeleteProfile(_ id: String, in controller: BrowserWindowController?) {
        guard let profiles = profileManager, let record = profiles.profile(id), profiles.profiles.count > 1 else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete “\(record.name)”?"
        alert.informativeText = "Its tabs, cookies, logins and other site data will be deleted. This can't be undone."
        let delete = alert.addButton(withTitle: "Delete")
        delete.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            if response == .alertFirstButtonReturn { self?.deleteProfile(id) }
        }
        if let window = controller?.window {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }

    /// Closes the profile's tabs in every window (without saving), then deletes it.
    private func deleteProfile(_ id: String) {
        guard let profiles = profileManager, profiles.profiles.count > 1 else { return }
        for controller in windowControllers {
            withAnimation(.easeInOut(duration: 0.25)) {
                controller.session.removeProfile(id)
            }
        }
        do {
            try profiles.delete(id)
        } catch {
            showWarning("The profile could not be deleted", detail: "\(error)")
        }
    }

    // MARK: App lifecycle

    /// Another launch with the same data folder was handed to this instance: come forward.
    func bringToFront() {
        NSApp.activate(ignoringOtherApps: true)
        windowControllers.first?.window?.makeKeyAndOrderFront(nil)
    }

    /// Asked by UBApplication before quitting: save every window's tabs now, before
    /// UBEngine closes the browsers (closing must not change the saved session).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for controller in windowControllers {
            controller.session.shutDown()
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
        profileManager?.tearDown()
        profileManager = nil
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

- [ ] **Step 11: SmokeRunner (minimal, so this task builds).** In `SmokeRunner.swift`:
- Replace the stored `state` with `private let session: WindowSession` plus `private var state: WindowState { session.current }`.
- Change the initializer to `init(config: SmokeConfig, session: WindowSession, window: NSWindow?)`.
- In the `switch config.scenario` inside `check()`, add `case .profilesWrite, .profilesCheck: break`.

Task 8 replaces this file entirely.

- [ ] **Step 12: Build**

Run: `make build 2>&1 | grep -E "error|warning:" | grep -v appintents`
Expected: no output. Fix compile errors minimally. If code in this plan doesn't compile, correct it here and in the code, and list each change in the report.

- [ ] **Step 13: Existing smoke runs still pass**

Run: `make smoke`
Expected: `SMOKE PASS` (page, popup, session-write and session-check). The first profile is still `personal`, so the existing checks hold.

- [ ] **Step 14: Commit**

```bash
git add App/Sources
git commit -m "feat(app): profiles with switcher, swipe, tint, editor and hover-reveal sidebar"
```

---

### Task 8: End-to-end profile isolation test

**Files:**
- Rewrite: `App/Sources/SmokeRunner.swift`
- Modify: `scripts/smoke.sh`

- [ ] **Step 1: Replace `SmokeRunner.swift`**

```swift
import AppKit
import UsunCore

/// Runs one smoke scenario (see SmokeConfig.Scenario), writes the result, then quits.
/// It polls every 0.1 s: profile switches replace the WindowState it would observe.
final class SmokeRunner {
    static let firstPageTitle = "Usun Smoke OK"
    static let secondPageName = "tab-two.html"
    static let cookieURL = "https://isolation.usun.test/"
    static let cookieName = "usun_isolation"

    private let config: SmokeConfig
    private let session: WindowSession
    private var state: WindowState { session.current }
    private weak var window: NSWindow?
    private let started = Date()
    private var timer: Timer?
    private var finished = false
    private var openedSecondTab = false
    private var startedProfiles = false
    /// nil until the cookie check has run: "ok" or what went wrong.
    private var cookieResult: String?

    init(config: SmokeConfig, session: WindowSession, window: NSWindow?) {
        self.config = config
        self.session = session
        self.window = window
    }

    func start() {
        if config.scenario == .sessionCheck, let problem = restoredSessionProblem() {
            return fail(problem)
        }
        if config.scenario == .profilesCheck {
            if let problem = restoredProfilesProblem() { return fail(problem) }
            checkCookies()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.check()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + config.timeout) { [weak self] in
            self?.finish(ok: false)
        }
    }

    private func check() {
        guard !finished, let selected = state.selected else { return }
        // The live page title, not the record: a restored record already has the saved
        // title, and the check runs must see the page really load.
        let title = selected.tab?.title ?? ""
        let onFirstProfile = state.profileRecord.id == ProfileRecord.firstProfile.id
        switch config.scenario {
        case .page, .sessionCheck:
            if title == config.expectedTitle { finish(ok: true) }
        case .sessionWrite:
            if !openedSecondTab, title == Self.firstPageTitle {
                openedSecondTab = true
                state.newTab(url: secondPageURL)
            } else if openedSecondTab, title == config.expectedTitle {
                finish(ok: true)
            }
        case .profilesWrite:
            if !startedProfiles, onFirstProfile, title == Self.firstPageTitle {
                startedProfiles = true
                startProfilesWrite()
            } else if startedProfiles, !onFirstProfile, title == config.expectedTitle, let cookieResult {
                cookieResult == "ok" ? flushThenFinish() : fail(cookieResult)
            }
        case .profilesCheck:
            if !onFirstProfile, title == config.expectedTitle, let cookieResult {
                cookieResult == "ok" ? finish(ok: true) : fail(cookieResult)
            }
        }
    }

    private var secondPageURL: URL {
        config.url.deletingLastPathComponent().appendingPathComponent(Self.secondPageName)
    }

    /// profiles-write: a persistent cookie in profile 1, then profile 2 with tab-two.html.
    private func startProfilesWrite() {
        let profiles = session.profiles
        guard let first = profiles.context(for: ProfileRecord.firstProfile.id) else {
            return fail("no context for the first profile")
        }
        let cookie = UBCookie(name: Self.cookieName, value: "first")
        cookie.expires = Date().addingTimeInterval(86_400)  // persistent: the check run reads it
        first.setCookie(cookie, forURL: Self.cookieURL) { [weak self] success in
            guard let self else { return }
            guard success else { return self.fail("Chromium refused the test cookie") }
            do {
                let second = try profiles.create(name: "Smoke Two", icon: "🪐", color: "#6aa8ff")
                guard self.session.switchTo(second.id) else {
                    return self.fail("could not switch to the new profile")
                }
                self.state.newTab(url: self.secondPageURL)
                self.checkCookies()
            } catch {
                self.fail("could not create a profile: \(error)")
            }
        }
    }

    /// The cookie must be in profile 1 and not in profile 2.
    private func checkCookies() {
        let profiles = session.profiles
        let ids = profiles.profiles.map(\.id)
        guard ids.count == 2, ids[0] == ProfileRecord.firstProfile.id,
              let first = profiles.context(for: ids[0]), let second = profiles.context(for: ids[1])
        else { return fail("expected 2 profiles, found \(ids)") }
        first.cookies(forURL: Self.cookieURL) { [weak self] firstCookies in
            second.cookies(forURL: Self.cookieURL) { secondCookies in
                guard let self else { return }
                let firstValue = firstCookies.first { $0.name == Self.cookieName }?.value
                if firstValue != "first" {
                    self.cookieResult = "profile 1 lost its cookie (found \(firstValue ?? "none"))"
                } else if secondCookies.contains(where: { $0.name == Self.cookieName }) {
                    self.cookieResult = "the cookie leaked into profile 2"
                } else {
                    self.cookieResult = "ok"
                }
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

    /// profiles-check: profile 2 is shown again with tab-two.html selected, and profile 1's
    /// saved tabs are still just smoke.html.
    private func restoredProfilesProblem() -> String? {
        let profiles = session.profiles
        guard profiles.profiles.count == 2 else {
            return "expected 2 profiles, found \(profiles.profiles.map(\.id))"
        }
        guard state.profileRecord.id != ProfileRecord.firstProfile.id else {
            return "the main window shows profile 1, not the profile it showed last"
        }
        guard state.selected?.url.hasSuffix("/" + Self.secondPageName) == true else {
            return "profile 2's selected tab is \(state.selected?.url ?? "none")"
        }
        let firstTabs = ((try? profiles.store.openTabs(profileID: ProfileRecord.firstProfile.id)) ?? []).map(\.url)
        guard firstTabs.count == 1, firstTabs[0].hasSuffix("/smoke.html") else {
            return "profile 1's saved tabs are \(firstTabs)"
        }
        return nil
    }

    /// Writes profile 1's cookies to disk before quitting, so the check run finds them.
    private func flushThenFinish() {
        guard let first = session.profiles.context(for: ProfileRecord.firstProfile.id) else {
            return finish(ok: true)
        }
        first.flushCookies { [weak self] in self?.finish(ok: true) }
    }

    private func fail(_ problem: String) {
        NSLog("Usun smoke: %@", problem)
        finish(ok: false)
    }

    private func finish(ok: Bool) {
        guard !finished else { return }
        finished = true
        timer?.invalidate()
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
        // The brand fonts must be bundled and registered (Task 6).
        let fontsOK = NSFont(name: "Inter", size: 12) != nil && NSFont(name: "Sora", size: 12) != nil
        if !fontsOK {
            NSLog("Usun smoke: the Inter and Sora fonts are not available")
        }
        let result = SmokeConfig.Result(
            ok: ok && strays.isEmpty && tabsOK && fontsOK,
            title: state.selected?.tab?.title ?? state.selected?.record.title ?? "",
            url: state.selected?.url ?? "",
            elapsedMs: Int(Date().timeIntervalSince(started) * 1000)
        )
        do {
            try config.write(result)
        } catch {
            NSLog("Usun smoke: could not write result: \(error)")
        }
        // Not from inside a callback: quit on the next run-loop turn.
        DispatchQueue.main.async {
            NSApp.terminate(nil)
        }
    }
}
```

- [ ] **Step 2: `scripts/smoke.sh`**

1. Add `profiles` to the comment block at the top:

```bash
#   profiles  a cookie set in profile 1 stays there (not in a new profile 2), survives a
#             relaunch, and the main window comes back on profile 2 with its tab
```

2. Before the final `echo "SMOKE PASS"`, add:

```bash
if want profiles; then
  run_app profiles-write smoke.html profiles-write "Usun Tab Two" "$WORK/profiles" tab-two.html
  if ! ls -d "$WORK/profiles/Profiles"/p-* >/dev/null 2>&1; then
    echo "No p-* profile folder after profiles-write" >&2
    exit 1
  fi
  run_app profiles-check smoke.html profiles-check "Usun Tab Two" "$WORK/profiles" tab-two.html
fi
```

3. Update the `SMOKE_ONLY=` list in the header comment to `page|popup|session|profiles`.

- [ ] **Step 3: Run everything**

Run: `make build && make smoke`
Expected: six `PASS:` lines (page, popup, session-write, session-check, profiles-write, profiles-check), then `SMOKE PASS`. `pgrep -fl "Usun Browser"` prints nothing afterwards.

- [ ] **Step 4: Prove isolation is really checked**

Temporarily make `checkCookies` read **profile 1's** context for both profiles (replace `second` with `first` in the inner call), rebuild, and run `SMOKE_ONLY=profiles scripts/smoke.sh; echo "exit=$?"`.

Expected: `profiles-write` fails with `the cookie leaked into profile 2` and `exit=1`. Revert, rebuild, and run `make smoke` to see `SMOKE PASS`. Don't commit the broken state.

- [ ] **Step 5: Prove the cookie must survive a relaunch**

Temporarily make `startProfilesWrite` set a **session** cookie expiring in the past (`Date().addingTimeInterval(-60)`, which Chromium drops), rebuild, and run `SMOKE_ONLY=profiles scripts/smoke.sh; echo "exit=$?"`.

Expected: it fails, with `profile 1 lost its cookie` or a refused cookie, and `exit=1`. Revert, rebuild, and run `make smoke` to see `SMOKE PASS`.

- [ ] **Step 6: Commit**

```bash
git add App/Sources/SmokeRunner.swift scripts/smoke.sh
git commit -m "test(smoke): cookies stay in their profile and survive a relaunch"
```

---

### Task 9: README, plan series and manual checks

**Files:**
- Modify: `README.md`, `docs/superpowers/plans/2026-11-24-usun-browser-01-foundation.md`

- [ ] **Step 1: README.**
- Change the status block to:

```markdown
> Status: early development (plan 2B of 7: profiles). Profiles with their own logins and
> cookies, switched from the sidebar like Usun Terminal's, each with Pinned and Today tabs
> that are saved and restored.
```

- Add these rows to the keyboard-shortcut table, at the top, before **Tabs**:

```markdown
| **Profiles** | New profile | <kbd>⌘</kbd><kbd>⇧</kbd><kbd>N</kbd> |
| | Edit current profile | <kbd>⌘</kbd><kbd>,</kbd> |
| | Switch profile | <kbd>⌥</kbd><kbd>⌘</kbd><kbd>1</kbd>–<kbd>9</kbd> · <kbd>⌥</kbd><kbd>⌘</kbd><kbd>↑</kbd>/<kbd>↓</kbd> · two-finger swipe on the sidebar · click an icon |
```

- Brand voice (brand guidelines §06): directly under the README's bold one-line description, add the line `*We build the tools we wish existed.*`. In the closing "Usun family" section, refer to the parent brand as **USUN** and link `docs/brand/usun-brand-guidelines.md`.
- In "How it works", change the profile bullet to: "Each Profile has its own isolated storage (cookies, logins, cache) under `~/Library/Application Support/Usun Browser/Profiles/`, and an automated test checks that cookies never cross profiles."

- [ ] **Step 2: Plan series.** In `docs/superpowers/plans/2026-11-24-usun-browser-01-foundation.md`, change `**2B Profiles** = next` in the Plan 2 row to `**2B Profiles** = plan 2026-11-25-usun-browser-02b-profiles.md, done`.

- [ ] **Step 3: Full check**

Run: `make test && make smoke`
Expected: `Executed 96 tests, with 0 failures` (or the Task 4 total), then `SMOKE PASS` with six runs.

- [ ] **Step 4: Commit**

```bash
git add README.md docs/superpowers/plans/2026-11-24-usun-browser-01-foundation.md
git commit -m "docs: profile shortcuts in README; Plan 2B done"
```

- [ ] **Step 5: Manual checks** (for the human, with `make run`):

0. **Brand look:**
   - The window is deep navy, text is Inter, and "No tabs open" uses Sora.
   - The selected tab has a thin blue-to-violet bar, and buttons use the gradient.
   - The first profile is Astral Blue. Compare against `docs/brand/usun-brand-guidelines.md`.
1. **New profile:**
   - ⌘⇧N opens New Profile with a suggested name, the next unused icon and the next color. Save it.
   - The sidebar slides to the new profile, the window tint changes color, and the new profile has one blank tab.
2. **Switching profiles:**
   - Click the first profile's icon; your earlier tabs are back.
   - ⌥⌘1 / ⌥⌘2 and ⌥⌘↓ / ⌥⌘↑ switch too.
   - A two-finger swipe left or right on the sidebar switches. A vertical scroll of the tab list doesn't.
3. **Isolation:** log in to a site in profile 1, then open the same site in profile 2. You're logged out there. Back in profile 1, you're still logged in.
4. **Background tabs keep running:** play audio or a video in profile 1, then switch to profile 2. It keeps playing, as Terminal sessions keep running.
5. **Edit profile:**
   - ⌘, (or the slider button next to the profile name) opens Edit Profile.
   - Change the name, icon and color, and Save. The title row, the icon in the bar and the tint all update.
   - Relaunch: the change is kept and the tabs are still there.
6. **Relaunch:** quit on profile 2 and relaunch. The window opens on profile 2 with its tabs; profile 1's tabs are there when you switch.
7. **Delete profile:**
   - Right-click a profile icon → Delete Profile…, then confirm. Its tabs close, the window switches to another profile, and the icon is gone.
   - Delete is disabled when only one profile is left.
   - Quit and relaunch: the deleted profile's folder in `~/Library/Application Support/Usun Browser/Profiles/` is gone.
8. **Sidebar hover-reveal:**
   - Hide the sidebar with ⌘S, then move the pointer to the window's left edge. The sidebar slides out over the page (the page doesn't move) and slides back when you leave it.
   - ⌘S shows it for good.
9. **⌘N:** opens an extra window on the current profile. Switching profile in it doesn't change the main window.
10. **Plan 2A behaviour still works in every profile:** tabs, pinning, ⌘W, ⌘⇧T and the crash panel.

## Done when

- `make test`: 96 core tests pass.
- `make smoke`: six runs pass:
  - page, popup, session-write, session-check (from Plans 1 and 2A);
  - profiles-write and profiles-check. These prove that a cookie stays in its profile, survives a relaunch, that the window restores the profile it showed last, and that each profile keeps its own tabs.
- The manual checks above pass, or any failures are recorded.
