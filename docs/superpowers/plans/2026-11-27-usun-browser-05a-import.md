# Usun Browser — Plan 5A: Import from Arc, Chrome, Brave and Edge Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A one-time import (File › Import from Another Browser…) that brings in:
- from **Arc**: every Space as a Usun Profile, with its name, emoji, colour, favorites, pinned tabs and today tabs;
- from **Arc, Chrome, Brave and Edge**: each browser profile's bookmarks, history and cookies (logins).

Firefox and Chrome-family open tabs are Plan 5B.

**Architecture:**
- **UsunCore** (pure Swift, unit-tested with small fixtures built in the tests):
  - `ArcSidebar` parses `StorableSidebar.json`.
  - `ChromiumData` reads `Local State`, `Bookmarks`, `History`, `Cookies` and the `Login Data` count from a *copy* of a profile folder.
  - `ChromiumCookieCrypto` decrypts cookie values (PBKDF2 + AES-128-CBC via CommonCrypto).
  - `ImportSource` describes the four browsers.
  - `Importer` writes profiles, tabs, bookmarks and history into `BrowserStore`. Each data type gets its own transaction, and a summary is returned.
- **The app:**
  - reads each browser's "Safe Storage" password from the Keychain (macOS shows its own prompt);
  - checks the source browser isn't running;
  - runs the importer;
  - writes the decrypted cookies into each new Profile through the engine's cookie manager (`UBProfileContext.setCookie`);
  - shows a sheet for choosing what to import and a summary at the end.

**Tech Stack:** Swift 6 (UsunCore; SQLite3, CommonCrypto, Foundation), Swift 5 app (SwiftUI sheet, Security.framework Keychain), Objective-C++ (`UBCookie.sameSite`), XCTest, bash smoke test.

**Spec:** `docs/superpowers/specs/2026-11-24-usun-browser-design.md` §7 (import), §9 (import fails partway), §10 (importer tests), §2 (privacy).
**Builds on:** Plans 1–3B. Before starting, read:
- `Packages/UsunCore/Sources/UsunCore/BrowserStore.swift`, `HistoryStore.swift`, `BookmarkStore.swift`, `Database.swift`, `ProfilePalette.swift`;
- `App/Sources/ProfileManager.swift`, `AppDelegate.swift`, `App/Sources/Engine/UBCookie.h`, `UBProfileContext.h/.mm`, `App/Sources/SmokeRunner.swift`.

---

## Decisions (read before starting)

- **Privacy (spec §7.2):**
  - Source files are never opened in place. The profile's files (with any `-wal`/`-shm`/`-journal`) are copied to a temporary folder first; the copy is read and then deleted.
  - Decrypted cookie values and the Safe Storage password exist only in memory. They are never logged and never written anywhere except into the target Profile through the engine.
  - Nothing leaves the Mac.
- **Sources** (`ImportSource`, all under `~/Library/Application Support/`):

  | Browser | Data folder | Keychain service / account | Bundle id |
  |---|---|---|---|
  | Arc | `Arc/User Data` (+ `Arc/StorableSidebar.json`) | `Arc Safe Storage` / `Arc` | `company.thebrowser.Browser` |
  | Chrome | `Google/Chrome` | `Chrome Safe Storage` / `Chrome` | `com.google.Chrome` |
  | Brave | `BraveSoftware/Brave-Browser` | `Brave Safe Storage` / `Brave` | `com.brave.Browser` |
  | Edge | `Microsoft Edge` | `Microsoft Edge Safe Storage` / `Microsoft Edge` | `com.microsoft.edgemac` |

  A source is offered only if its data folder has a `Local State` file.
- **Arc's sidebar file** (format checked on a real install, version 1):
  - **Where the models are:** `sidebarSyncState.spaceModels` and `sidebarSyncState.items` are arrays that alternate an id string with an object. The model is the object's `value` (or the object itself if it has no `value`). Space order is `sidebarSyncState.container.value.orderedSpaceIDs`. If `sidebarSyncState` is missing, use the element of `sidebar.containers` that has `spaces` and `items` (same alternating layout).
  - **A space** has:
    - `id` and `title`;
    - `profile`: `{"default": true}` → the folder `Default`; `{"custom": {"_0": {"directoryBasename": "Profile 1"}}}` → that folder;
    - `customInfo.iconType`: `{"emoji_v2": "🙂"}` (use it), or `{"icon": "name"}` (no emoji: take the next palette icon);
    - `customInfo.windowTheme.primaryColorPalette.midTone` `{red, green, blue}` (0…1 floats → `#rrggbb`, clamped; missing → the next palette colour);
    - `containerIDs`, which pairs the words `"pinned"` and `"unpinned"` with a container item id, in either order: `["unpinned", ID, "pinned", ID]`.
  - **An item** has `id`, `childrenIds` (ordered), `title` (the user's own name, or null) and `data`, which is one of:
    - `{"tab": {"savedURL", "savedTitle", "timeLastActiveAt"}}` (seconds since 2001-01-01, the same as `Date(timeIntervalSinceReferenceDate:)`);
    - `{"list": {}}` (a folder);
    - `{"itemContainer": {…}}`.
  - **Walking:** start at the container id and follow `childrenIds` in order. A tab is emitted; a folder is walked in place (folders are flattened, spec §7.1). Unknown ids and cycles are skipped.
  - **Favorites (top apps):** items whose `data.itemContainer.containerType.topApps._0` is a profile object hold that Arc profile's favorites as children. The parser returns them per Arc profile folder; they become pinned tabs, ahead of the pinned ones, of the **first chosen** Space (in order) that uses that folder. Favorites are per Arc profile, not per Space, so they'd otherwise be repeated in every Space.
  - **A tab's title** is its `title` if the user set one (it becomes `customTitle`), and `savedTitle` is the page title. Only `http`, `https` and `file` URLs are imported.
  - **Sections:** pinned (and favorites) → `.pinned`; unpinned → `.today`, with `lastActive` from `timeLastActiveAt` (now, if missing). The normal 12-hour archiving then applies as usual.
- **Chromium profile data:**
  - **Profiles:** `Local State` → `profile.info_cache` → `{directory: {"name": …}}`. If the cache is empty, the single profile `Default`.
  - **Bookmarks:** the `Bookmarks` JSON → `roots.bookmark_bar`, `roots.other`, `roots.synced`, walked depth-first. Entries with `"type": "url"` give `name`, `url` and `date_added` (a string of microseconds since 1601-01-01 UTC). Folders are flattened (BookmarkStore has none). Only http/https/file.
  - **History:** the `History` SQLite → `SELECT url, title, visit_count, last_visit_time FROM urls WHERE hidden = 0`. `last_visit_time` is microseconds since 1601. Only visits within `HistoryStore.retention` (a year) are imported, and only http/https/file.
  - **Cookies:** the `Cookies` SQLite (or `Network/Cookies`) → `host_key, name, value, encrypted_value, path, expires_utc, is_secure, is_httponly, samesite, has_expires, top_frame_site_key`, plus `meta.version`.
    - Partitioned cookies (non-empty `top_frame_site_key`) are skipped.
    - Expired cookies are skipped.
    - If `value` is non-empty it is used as is.
  - **Cookie decryption (macOS):** for `encrypted_value` starting with `v10`:
    - key = PBKDF2-HMAC-SHA1(password = the Safe Storage password, salt = `"saltysalt"`, 1003 iterations, 16 bytes);
    - AES-128-CBC with an IV of 16 spaces (0x20) and PKCS7 padding, over the bytes after the 3-byte prefix;
    - if `meta.version >= 24`, the plaintext starts with the 32-byte SHA-256 of `host_key`. Verify it and strip it; on a mismatch the cookie is skipped and counted as failed.
    - The value must be valid UTF-8.
  - **Chromium time:** `Date(timeIntervalSince1970: micros / 1_000_000 - 11_644_473_600)`.
  - **Saved passwords** are never imported: only `SELECT count(*) FROM logins` from `Login Data` is read, for the summary (spec §7.2).
- **Mapping (spec §7.1):**
  - **Arc:** each chosen Space → a new Usun Profile (the Space's title, emoji and colour) with its tabs, plus the bookmarks, history and cookies of the Arc profile folder the Space uses. Two Spaces on one folder both get that folder's data.
  - **Chrome, Brave, Edge:** each chosen browser profile → a new Usun Profile named `"<Browser> – <profile name>"`, with the next palette icon and colour, bookmarks, history and cookies. It starts with no tabs.
  - **An import always creates new Profiles.** It never merges into an existing one. Importing twice makes duplicates, which the user can delete (⌘, › Delete). The summary says which Profiles were created.
- **Writing (spec §9):**
  - For each new Profile, each of these runs in its own transaction: the profile row with its tabs, the bookmarks, the history. A failure in one is recorded in the summary and the others still run.
  - Cookies are written by the app after the Profile's engine context exists. Failures are counted, not fatal.
  - History import is a bulk upsert, `HistoryStore.importEntries`: an existing row keeps the larger visit count and the later visit; the imported title replaces its title only if it is non-empty and the row had none or the imported visit is the later one. Rows are written in transactions of 5,000.
- **The running-browser rule (spec §7.2):** the app refuses to import from a browser that is running (`NSRunningApplication` by bundle id) and says so: "Quit Arc, then try again". A smoke run skips this check and the Keychain: it passes the fixture's password in `USUN_SMOKE_IMPORT_PASSWORD`.
- **Cookies into the engine:** `UBCookie` gains `sameSite` (`unspecified`, `none`, `lax`, `strict`; Chromium's column: -1, 0, 1, 2).
  - The cookie's URL is `https://` or `http://` (by `is_secure`) + the host (the leading dot removed) + the path.
  - `domain` is set only for domain cookies (`host_key` starts with `.`). Host-only cookies leave it empty.
  - Session cookies (no expiry) are imported too.
  - After all cookies of a Profile are set, the store is flushed.
- **UI:** File › "Import from Another Browser…" opens a sheet with:
  - the detected browsers, each with its Spaces (Arc) or profiles as checkboxes, all on by default;
  - what to import: Tabs (Arc only), Bookmarks, History, Cookies (logins);
  - a line explaining the Keychain prompt;
  - Import and Cancel.

  While importing, the sheet shows a progress line per Profile. At the end it shows the summary: per Profile, the counts of tabs, bookmarks, history entries and cookies, anything skipped or failed and why, and "N saved passwords were found and not imported (use a password manager's own import)". Then the window switches to the first imported Profile.
- **Not in 5A (recorded for 5B):** Firefox (places.sqlite, cookies.sqlite, sessionstore mozlz4), Chrome-family open tabs (the binary SNSS session files), and a first-launch import screen.

## File map

```
Packages/UsunCore/Sources/UsunCore/Import/
  ImportSource.swift        the four browsers: folder, keychain names, bundle id; detection
  ImportModels.swift        ImportedProfile/Tab/Bookmark/Visit/Cookie, ImportSummary
  ArcSidebar.swift          StorableSidebar.json → spaces with tabs
  ChromiumData.swift        Local State, Bookmarks, History, Cookies, Login Data count (from a copy)
  ChromiumCookieCrypto.swift  key derivation and v10 decryption (CommonCrypto)
  Importer.swift            writes ImportedProfile into BrowserStore; summary
Packages/UsunCore/Sources/UsunCore/HistoryStore.swift   modify: importEntries
Packages/UsunCore/Tests/UsunCoreTests/Import/
  ArcSidebarTests, ChromiumDataTests, ChromiumCookieCryptoTests, ImporterTests, ImportFixtures.swift
App/Sources/Engine/UBCookie.h/.mm, UBProfileContext.mm   modify: sameSite
App/Sources/Import/
  ImportController.swift    detection, running check, Keychain, runs the import, cookies
  ImportSheet.swift         the SwiftUI sheet (choose, progress, summary)
App/Sources/AppDelegate.swift, MainMenu.swift, ProfileManager.swift   modify
App/Sources/SmokeRunner.swift, Packages/.../SmokeConfig.swift, scripts/smoke.sh   modify: import scenario
scripts/make-import-fixture.py   create: builds a fake Arc install for the smoke run
README.md, CHANGELOG.md, plan series   modify
```

---

### Task 1: Import models, sources and the Arc sidebar parser

**Files:** Create `Import/ImportSource.swift`, `Import/ImportModels.swift`, `Import/ArcSidebar.swift`, tests `Import/ArcSidebarTests.swift`, `Import/ImportFixtures.swift`.

- [ ] **Step 1: Models** (`ImportModels.swift`), all `Equatable, Sendable`:

```swift
public struct ImportedTab { public var url: String; public var title: String; public var customTitle: String?; public var isPinned: Bool; public var lastActive: Date? }
public struct ImportedBookmark { public var url: String; public var title: String; public var created: Date? }
public struct ImportedVisit { public var url: String; public var title: String; public var visitCount: Int; public var lastVisit: Date }
public enum ImportedSameSite: Int, Sendable { case unspecified = -1, none = 0, lax = 1, strict = 2 }
public struct ImportedCookie { public var host: String /* host_key, may start with "." */; public var name: String; public var value: String; public var path: String; public var expires: Date?; public var isSecure: Bool; public var isHTTPOnly: Bool; public var sameSite: ImportedSameSite }
/// One Profile to create: an Arc Space or a Chromium browser profile.
public struct ImportedProfile { public var name: String; public var icon: String? /* emoji */; public var color: String? /* #rrggbb */; public var tabs: [ImportedTab]; public var bookmarks: [ImportedBookmark]; public var history: [ImportedVisit]; public var cookies: [ImportedCookie]; public var savedPasswordCount: Int }
```

Give each a public memberwise `init` with defaults for the optional and collection fields.

- [ ] **Step 2: Sources** (`ImportSource.swift`): `public enum ImportSource: String, CaseIterable, Sendable { case arc, chrome, brave, edge }` with:
  - `displayName`;
  - `dataFolder(in applicationSupport: URL) -> URL`;
  - `keychainService`, `keychainAccount`, `bundleIdentifier` (the table in Decisions);
  - `arcSidebarFile(in:) -> URL?` (Arc only);
  - `static func available(in applicationSupport: URL) -> [ImportSource]`, those whose data folder contains `Local State`.

- [ ] **Step 3: Failing tests** (`ArcSidebarTests.swift`), with a JSON fixture built in `ImportFixtures.swift` (`static let arcSidebar: Data`). The fixture has two spaces in `orderedSpaceIDs` order B, A, in the alternating id/object layout with `value` wrappers:
  - **Space A "Work":** emoji `💼`; midTone {red 0, green 0.76, blue 1}; profile custom `Profile 1`. Its pinned container holds: a tab; a folder with two tabs, one of them with a custom `title`; and a `chrome://settings` tab. Its unpinned container holds one tab with `timeLastActiveAt`.
  - **Space B "Home":** `{"icon": "star"}`, no windowTheme, profile default, empty containers.
  - **A topApps container** for profile `Profile 1` with one favorite tab.
  - **One child id** that doesn't exist, and a folder that lists itself.

  Assert:
  - the order of spaces (Home, Work);
  - Work's `icon == "💼"`, `color == "#00c2ff"`, `profileDirectory == "Profile 1"`;
  - Work's tabs, in order: the favorite (pinned), then the pinned tab, the two folder tabs (pinned, one with `customTitle`), then the today tab with its date; the `chrome://` tab is absent;
  - Home's `icon == nil`, `color == nil`, `profileDirectory == "Default"`, no tabs;
  - the legacy layout (`sidebar.containers` without `sidebarSyncState`) parses the same;
  - malformed JSON throws `ArcSidebar.Error.unreadable`.

- [ ] **Step 4: Implement** `ArcSidebar.swift`: `public enum ArcSidebar { public struct Space: Equatable, Sendable { id, title, icon: String?, color: String?, profileDirectory: String, tabs: [ImportedTab] }; public static func spaces(from data: Data) throws -> [Space] }`, using `JSONSerialization` and the rules in Decisions. Keep it in one file with small private helpers (`models(in:)`, `walk(_:items:visited:)`, `hex(from:)`, `directory(of:)`).

- [ ] **Step 5:** `cd Packages/UsunCore && swift test` → 0 failures. Commit: `feat(core): import models, browser sources and the Arc sidebar parser`.

---

### Task 2: Chromium data readers and cookie decryption

**Files:** Create `Import/ChromiumData.swift`, `Import/ChromiumCookieCrypto.swift`; tests `Import/ChromiumDataTests.swift`, `Import/ChromiumCookieCryptoTests.swift`; extend `ImportFixtures.swift`.

- [ ] **Step 1: Crypto, test first.** `ChromiumCookieCrypto`:

```swift
public enum ChromiumCookieCrypto {
    /// PBKDF2-HMAC-SHA1(password, "saltysalt", 1003 iterations) → 16 bytes.
    public static func key(fromSafeStoragePassword password: String) -> Data
    /// The cookie's value from `encrypted_value` ("v10" + AES-128-CBC, IV of 16 spaces).
    /// With `databaseVersion >= 24` the plaintext starts with SHA-256(hostKey), which is
    /// checked and removed. Nil if it can't be decrypted or isn't UTF-8.
    public static func decrypt(_ encrypted: Data, key: Data, hostKey: String, databaseVersion: Int) -> String?
    /// The reverse, for tests and the smoke fixture only.
    static func encrypt(_ value: String, key: Data, hostKey: String, databaseVersion: Int) -> Data
}
```

Tests:
  - A known vector: password `"peanuts"` gives a key with hex `d9a09d499b4e1b7461f28e67972c6dbd`. Verify with `python3 -c "import hashlib;print(hashlib.pbkdf2_hmac('sha1',b'peanuts',b'saltysalt',1003,16).hex())"` and use whatever it prints.
  - Round trips for version 23 (no hash prefix) and version 24 (hash prefix).
  - A wrong key → nil.
  - A wrong host with version 24 → nil.
  - A value without the `v10` prefix → nil.
  - Non-UTF-8 plaintext → nil.

  Implement with CommonCrypto (`CCKeyDerivationPBKDF`, `CCCrypt`, `CC_SHA256`).

- [ ] **Step 2: Readers, tests first.** `ChromiumData`:

```swift
public enum ChromiumData {
    public struct BrowserProfile: Equatable, Sendable { public var directory: String; public var name: String }
    public static func profiles(localState: Data) -> [BrowserProfile]          // sorted by directory, Default first
    public static func bookmarks(from data: Data) -> [ImportedBookmark]
    public static func date(fromChromiumMicroseconds value: Int64) -> Date
    /// Reads from `profileFolder` after copying the files it needs to a temporary folder
    /// (never opens the browser's own files). `now` decides what has expired or is too old.
    public static func history(profileFolder: URL, now: Date) throws -> [ImportedVisit]
    public static func cookies(profileFolder: URL, key: Data?, now: Date) throws -> (cookies: [ImportedCookie], failed: Int)
    public static func savedPasswordCount(profileFolder: URL) -> Int
    static func withCopy<T>(of file: URL, _ body: (URL) throws -> T) throws -> T   // copies file + -wal/-shm/-journal, deletes after
}
```

  The tests build real SQLite files with `Database` in a temp folder (helpers in `ImportFixtures.swift`: `makeHistory(at:)`, `makeCookies(at:version:key:)`, `makeLoginData(at:)`), using the column lists in Decisions. They cover:
  - **`profiles`:** a two-profile `Local State`, an empty cache (→ `Default`), and garbage (→ `Default`).
  - **`bookmarks`:** nested folders across the three roots, a `javascript:` bookmark dropped, and the `date_added` conversion (13_390_000_000_000_000 → a 2025 date; assert the exact expected `Date`).
  - **`history`:** hidden rows and `chrome://` rows dropped, rows older than a year dropped, visit count and date kept.
  - **`cookies`:** each of these rows handled as Decisions say: a plaintext `value` row, a `v10` row (version 24), a partitioned row (skipped), an expired row (skipped), a session cookie (no expiry), a domain cookie (`.example.com`), a `samesite` value, a row that fails to decrypt (counted in `failed`), and `key == nil` (encrypted rows all counted as failed; plaintext rows still returned).
  - **`Network/Cookies`:** the file is found there too.
  - **The source file is not modified:** compare bytes before and after. A `-wal` next to it is copied too.
  - **`savedPasswordCount`:** returns the row count, and 0 when the file is missing.

- [ ] **Step 3:** `swift test` → 0 failures. Commit: `feat(core): read Chromium profiles, bookmarks, history and cookies (decrypted) from a copy`.

---

### Task 3: The importer and bulk history import

**Files:** Create `Import/Importer.swift`, tests `Import/ImporterTests.swift`; modify `HistoryStore.swift` (+ its tests).

- [ ] **Step 1: `HistoryStore.importEntries`, test first:**

```swift
    /// Adds imported visits in one transaction. A page already in the history keeps the
    /// larger visit count and the later visit; an empty title never replaces a title.
    /// Returns how many rows were written.
    @discardableResult
    public func importEntries(_ visits: [ImportedVisit], profileID: String) throws -> Int
```

  Test:
  - new rows;
  - a merge with an existing row (max count, later date, title kept when the import's is empty);
  - non-web URLs skipped;
  - credentials stripped (`URLCredentials.removed`);
  - the FTS index still consistent (`integrity-check`), and search finds an imported title.

- [ ] **Step 2: `Importer`, tests first:**

```swift
public struct ImportSummary: Equatable, Sendable {
    public struct Profile: Equatable, Sendable {
        public var profileID: String; public var name: String
        public var tabs: Int; public var bookmarks: Int; public var history: Int
        public var cookiesFound: Int            // the app fills in how many were set
        public var savedPasswords: Int
        public var problems: [String]           // "Bookmarks could not be imported: …"
    }
    public var profiles: [Profile]
}

public struct Importer {
    public init(store: BrowserStore, now: @escaping @Sendable () -> Date = Date.init)
    /// Creates one new Profile per ImportedProfile (name, icon and colour from it, or the
    /// next from ProfilePalette), then its tabs, bookmarks and history, each in its own
    /// transaction: a failure is recorded in `problems` and the rest still runs. Cookies
    /// are not written here (the engine does that): the summary only counts them.
    public func run(_ profiles: [ImportedProfile]) -> ImportSummary
}
```

  Rules to test:
  - **Profile rows:** ids from `ProfileRecord.newID()`; positions after the existing profiles; the palette suggestion when icon or colour is nil. A `ProfilePalette.suggestion(existing:)` call per profile must see the profiles created earlier in the same run.
  - **Tabs:** pinned tabs become `.pinned` in order and the others `.today` in order; `lastActive` is the tab's date or `now`; `created` is `now`.
  - **An empty name** becomes "Imported Profile".
  - **Bookmarks:** added through `BookmarkStore.add` (created = the bookmark's date or `now`), so duplicates within the import collapse on (profile, url).
  - **History:** added through `importEntries`.
  - **A failing step:** inject one by pre-creating a conflicting row, or with a store whose `bookmarks` table was dropped in the test. It is listed in `problems`, and the profile and the other data are still there.
  - **Existing profiles and their data** are untouched.

- [ ] **Step 3:** `swift test` → 0 failures. Commit: `feat(core): importer: new profiles with tabs, bookmarks and history; bulk history import`.

---

### Task 4: Cookies into the engine (`sameSite`)

**Files:** Modify `App/Sources/Engine/UBCookie.h/.mm`, `UBProfileContext.mm`.

- [ ] Add `typedef NS_ENUM(NSInteger, UBCookieSameSite) { UBCookieSameSiteUnspecified, UBCookieSameSiteNone, UBCookieSameSiteLax, UBCookieSameSiteStrict };` and `@property(nonatomic) UBCookieSameSite sameSite;` (default unspecified) to `UBCookie`. Map it both ways in `ToCefCookie` / `ToUBCookie` (`cef_cookie_same_site_t`: `CEF_COOKIE_SAME_SITE_UNSPECIFIED`, `_NO_RESTRICTION`, `_LAX_MODE`, `_STRICT_MODE`; check the names in `vendor/cef/include/internal/cef_types.h`).
- [ ] `make build && make smoke` (the profiles scenario sets and reads cookies; it must still pass). Commit: `feat(engine): cookies carry SameSite`.

---

### Task 5: The import controller (app)

**Files:** Create `App/Sources/Import/ImportController.swift`; modify `ProfileManager.swift`.

- [ ] **`ProfileManager.reload()`:** re-reads `profiles` from the store (the importer inserts rows directly) and publishes them.
- [ ] **`ImportController`** (a `final class`, main-thread; no UI here):

```swift
struct ImportChoice {            // one row of the sheet
    let id: String               // "arc:<spaceID>" or "chrome:Profile 1"
    let source: ImportSource
    let title: String            // "Work" or "Chrome – Person 1"
    let subtitle: String         // "Arc Space · 12 tabs" or "Browser profile"
    let profileDirectory: String
    let arcSpace: ArcSidebar.Space?
}
struct ImportOptions { var tabs = true; var bookmarks = true; var history = true; var cookies = true }

final class ImportController {
    init(profiles: ProfileManager, applicationSupport: URL = …userDomain Application Support…)
    /// What can be imported: Arc's Spaces, then each Chrome/Brave/Edge profile.
    func choices() -> [ImportChoice]
    /// Names of chosen browsers that are running (they must be quit first). Always empty
    /// in a smoke run.
    func runningBrowsers(for choices: [ImportChoice]) -> [String]
    /// Imports the chosen items. `progress` gets one line per step ("Work: reading
    /// cookies…"). Completion on the main thread with the summary (cookie counts filled in).
    func run(_ choices: [ImportChoice], options: ImportOptions,
             progress: @escaping (String) -> Void, completion: @escaping (ImportSummary) -> Void)
}
```

  How `run` works:
  1. **Passwords:** for each source among the choices with `options.cookies`, read the Safe Storage password once: `SecItemCopyMatching` with `kSecClassGenericPassword`, the service and account, and `kSecReturnData`. macOS shows its prompt. If the user denies it or the item is missing, add the problem line "Cookies were not imported: Keychain access to "<service>" was not allowed". In a smoke run, take `USUN_SMOKE_IMPORT_PASSWORD` instead and never touch the Keychain.
  2. **Reading:** on a background queue, build one `ImportedProfile` per choice with the `ChromiumData` readers (and the Arc space's tabs when `options.tabs`), honouring the options. A reader that throws becomes a problem line for that profile; it never aborts the import.
  3. **Writing:** back on the main thread, call `Importer(store:).run(...)`, then `profiles.reload()`.
  4. **Cookies:** for each created profile with cookies, get `profiles.context(for:)` and set the cookies **sequentially in batches** (chain the completions; never fire thousands at once). Build each `UBCookie` and URL as in Decisions. Count successes and failures, then call `flushCookies`. Add "N of M cookies imported" to the summary, and a problem line if any failed.
  5. **Completion:** call `completion(summary)`.

  The password and the decrypted cookies are never logged, and no `NSLog` prints a cookie name with its value.
- [ ] `make build`. Commit: `feat(app): import controller: sources, Keychain, readers, importer, cookies into the engine`.

---

### Task 6: The import sheet and menu

**Files:** Create `App/Sources/Import/ImportSheet.swift`; modify `MainMenu.swift`, `AppDelegate.swift`.

- [ ] **The sheet** (SwiftUI, brand look like `ProfileEditorView`: Midnight Navy, Inter, the gradient primary button). It has three states:
  1. **Choose:**
     - a list grouped by browser, with a checkbox per choice (title and subtitle), all on;
     - four toggles: Tabs, Bookmarks, History, Cookies (logins);
     - the note "To import logins, macOS will ask for access to each browser's "Safe Storage" key. Passwords saved in the browser are not imported.";
     - Import (disabled with nothing checked) and Cancel;
     - if a chosen browser is running: "Quit Arc, then try again." with a Retry button, instead of importing;
     - if nothing is found: "No Arc, Chrome, Brave or Edge data was found on this Mac.".
  2. **Importing:** a spinner and the latest progress line. No Cancel: the import is short and all-or-summary.
  3. **Summary:**
     - per created Profile, "Work: 12 tabs, 340 bookmarks, 5,210 history entries, 1,822 of 1,830 cookies", with its problems listed in the error red (`Theme.red`);
     - the passwords line when the count is above 0;
     - the limitation note from spec §7.3 ("Some sites (Google, banks) may still ask you to sign in again.");
     - a Done button, which closes the sheet and switches the window to the first imported Profile.
- [ ] **Menu:** File › "Import from Another Browser…" (after Open Location…, with a separator), action `AppDelegate.usunImport(_:)`. It presents the sheet on the key browser window, like `presentProfileEditor`, and is disabled while a sheet is attached.
- [ ] `make build && make smoke`. Commit: `feat(app): File › Import from Another Browser… (choose, progress, summary)`.

---

### Task 7: End-to-end: the import smoke scenario

**Files:** Create `scripts/make-import-fixture.py`; modify `SmokeConfig.swift` (+ test), `SmokeRunner.swift`, `scripts/smoke.sh`.

- [ ] **Fixture script** (`python3 -I scripts/make-import-fixture.py <dir> <password>`; standard library only). It builds a fake Application Support folder:
  - **`Arc/StorableSidebar.json`:** one Space "Smoke Space" (emoji 🧪, midTone 0/0.76/1, default profile) with a pinned tab `file://…/tests/Fixtures/smoke.html` (passed as an argument) and a today tab `…/tab-two.html`.
  - **`Arc/User Data/Local State`.**
  - **`Arc/User Data/Default/Bookmarks`:** one bookmark.
  - **`…/History`:** one visit, last week.
  - **`…/Cookies`:** version 24, with one cookie `usun_import=imported` for `.import.usun.test`, encrypted with the password as in Decisions. The script uses `hashlib.pbkdf2_hmac` and `openssl enc -aes-128-cbc -K … -iv 20202020202020202020202020202020` through `subprocess`.
  - **`…/Login Data`:** 2 rows.
- [ ] **Scenario `import`** (`USUN_SMOKE_IMPORT_ROOT` = the fixture folder, `USUN_SMOKE_IMPORT_PASSWORD`): after the first page loads, run `ImportController` on all choices with all options. When it completes, check:
  - a new Profile "Smoke Space" with icon 🧪 and colour `#00c2ff`;
  - its saved tabs: one pinned smoke.html and one today tab-two.html;
  - the bookmark and the history entry in the store (the history entry searchable);
  - the cookie `usun_import=imported` readable from the new Profile's context (`cookies(forURL: "https://import.usun.test/")`) and **absent** from the first profile;
  - the summary: 2 saved passwords and no problems.

  Then switch to the new Profile and pass when its pinned tab's title is "Usun Smoke OK".
- [ ] **smoke.sh:** build the fixture into `$WORK/import-src`, run the scenario, then check that the fixture's `Cookies` file is byte-identical to a copy taken before the run (the importer must not touch the source).
- [ ] **Prove it can fail:** a wrong `USUN_SMOKE_IMPORT_PASSWORD` must fail the cookie check. Restore it.
- [ ] `make test && make smoke` (11 scenarios). Commit: `test(smoke): import a fake Arc install: space, tabs, bookmarks, history and a decrypted cookie`.

---

### Task 8: Docs

- [ ] **README:** an "Import" paragraph (what comes over from which browser; passwords don't; nothing leaves the Mac) and the File menu item.
- [ ] **Spec §7:** note the 5A/5B split.
- [ ] **Plan series:** row 5 becomes `5A (plan 2026-11-27-usun-browser-05a-import.md, done)`, with 5B listing Firefox, Chrome-family open tabs and the first-launch import screen.
- [ ] **CHANGELOG:** "### Plan 5A: import (date)" under Unreleased.
- [ ] `make test && make smoke`. Commit: `docs: import in README and spec; Plan 5A done`.
- [ ] **Manual check for the human** (uses real data, so only the user does it):
  1. Quit Arc. Choose File › Import from Another Browser…, pick one Space first, and click Import. Approve the Keychain prompt.
  2. The new Profile has the Space's name, emoji and colour, and its pinned and today tabs.
  3. Open a site you were logged in to in Arc. You should still be logged in (some sites, like Google or banks, may ask again).
  4. ⌘T finds an Arc bookmark and a history page.
  5. Arc still works afterwards (its files weren't touched).
  6. Import a Chrome profile.

## Self-review notes

- **Spec §7 coverage:**
  - Arc Spaces, pinned tabs and folders (flattened): Tasks 1 and 3.
  - Bookmarks, history and cookies for Arc and the Chrome family: Tasks 2–5.
  - Password count only: Tasks 2 and 6.
  - Mechanics (copy first, running check, v10 decryption with the hash prefix, cookies through the engine): Tasks 2, 4 and 5.
  - Known limitations shown: Task 6.
  - §9, a transaction per data type and a summary: Task 3.
  - Deferred to 5B, as recorded: Firefox, and open tabs for Chrome-family browsers.
- **Names used across tasks:**
  - Core: `ImportSource`, `ImportedProfile/Tab/Bookmark/Visit/Cookie`, `ImportedSameSite`, `ArcSidebar.spaces(from:)`, `ArcSidebar.Space`, `ChromiumData.{profiles,bookmarks,history,cookies,savedPasswordCount,date}`, `ChromiumCookieCrypto.{key,decrypt}`, `HistoryStore.importEntries`, `Importer.run`, `ImportSummary`.
  - App: `ImportController.{choices,runningBrowsers,run}`, `ImportChoice`, `ImportOptions`, `ProfileManager.reload()`, `UBCookie.sameSite`.
  - Smoke: `USUN_SMOKE_IMPORT_ROOT`, `USUN_SMOKE_IMPORT_PASSWORD`.
