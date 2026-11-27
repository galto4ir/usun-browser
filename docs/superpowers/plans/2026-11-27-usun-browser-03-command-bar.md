# Usun Browser — Plan 3: Command Bar, History and Bookmarks Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The floating command bar (spec §6.4). **⌘T** opens it for a new tab and **⌘L** (or a click on the address) opens it to edit the current tab. It finds:
- open tabs (this profile first, then other profiles);
- archived tabs, bookmarks and history (per profile, full-text searched);
- commands;
- "Go to" an address, or "Search" the web with the chosen search engine.

Address resolution also gets smarter (a real TLD list, IPv6, ports, paths, `view-source:`, `mailto:`).

**Architecture:**
- **UsunCore:**
  - `SearchEngine` moves to its own file and gets a saved setting.
  - `AddressResolver` gets the Plan 1 follow-ups, with a generated IANA TLD list.
  - Schema v3 adds `history` (with an FTS5 trigram index kept by triggers) and `bookmarks`, both per profile with `ON DELETE CASCADE`.
  - `HistoryStore` and `BookmarkStore` sit beside `BrowserStore` on the same `Database`, and `BrowserStore` gains archived-tab search.
  - A pure `CommandBarRanker` turns a query and its sources into ordered results. It is fully unit-tested.
- **The app:**
  - `SearchSettings` holds the engine choice (app menu › Search Engine).
  - Tabs report page changes, so `WindowState` records visits and titles.
  - The command bar is a borderless child `NSPanel` hosting SwiftUI (`CommandBarController`, `CommandBarModel`, `CommandBarView`). The window controller opens it and carries out the chosen result.
  - The sidebar's address field becomes an address pill that opens the bar.
  - A new `command-bar` smoke scenario drives the bar end to end.

**Tech Stack:** Swift 5 mode (app) / Swift 6 (UsunCore), SwiftUI + AppKit, SQLite3 with FTS5 (system library, trigram tokenizer), XCTest.

**Spec:** `docs/superpowers/specs/2026-11-24-usun-browser-design.md` §6.2 (archived tabs searchable), §6.4 (command bar), §8 (`app.sqlite` holds history and bookmarks with FTS5), §2 (data stays on the Mac).
**Builds on:** Plans 1, 2A and 2B (merged to `main`). Read these before starting:
- `Packages/UsunCore/Sources/UsunCore/BrowserStore.swift` and `AddressResolver.swift`;
- `App/Sources/WindowState.swift`, `WindowSession.swift`, `BrowserWindowController.swift`, `SidebarView.swift` and `SmokeRunner.swift`.

---

## Decisions (read before starting)

- **History is per profile** like everything else in a profile (spec §4: nothing is shared), and deleting a profile deletes its history and bookmarks (`ON DELETE CASCADE`, which also fires the FTS triggers).
  - Only `http`, `https` and `file` pages are recorded or bookmarkable (`HistoryStore.isRecorded`), never `about:`, `data:` or `view-source:`.
  - One row per (profile, URL) with a visit count and last visit time. That is enough for ranking, and it keeps the importer (Plan 5) simple.
  - History is kept for a year: it is pruned at launch (`HistoryStore.retention`). History › Clear History… (and the command bar's "Clear History…") forgets the shown profile's history after a confirmation.
- **What counts as a visit:**
  - `TabViewModel` reports every state change with "is this a new page" (the URL differs from the last one it reported).
  - A new page records a visit with an empty title. The title is written once the page has finished loading, and again whenever it changes after that.
  - This avoids saving the previous page's title, which CEF still reports for a moment after the address changes.
- **Search:**
  - History uses an FTS5 external-content table with the `trigram` tokenizer (substring matching, any case), joined back to `history`. Words shorter than 3 characters can't use a trigram index, so they are matched with `LIKE` (with `\` escaping).
  - Bookmarks and archived tabs are few, so they use `LIKE` only.
  - The ranker re-scores everything in Swift with case- and diacritic-folding ("munchen" finds "München" in tabs, and in history whenever another word of 3+ letters hits the index).
- **Ranking (spec §6.4 order),** for a non-empty query:
  1. "Go to <address>" first, if the query is an address. Pressing Return on `github.com` must go there, not to a history page under it.
  2. Matching commands (every word starts a word of the title or keywords; at most 3).
  3. Open tabs in this profile (6).
  4. Open tabs in other profiles (3).
  5. Archived tabs (3).
  6. Bookmarks (4).
  7. History (6).
  8. "Search <engine> for …" last, if the query isn't an address.

  Within a group, the match score (title/address start 40, word start 25 or 15, substring 10 or 8, per word; every word must match) plus recency (and visit count for history) decides the order.
  - A URL already shown as an open tab doesn't appear again lower down. `https://www.x.com/` and `http://x.com` count as the same.
  - An empty query shows this profile's open tabs, most recently used first (8).
  - The tab being edited (⌘L) is never offered as a tab to switch to.
- **Choosing a result:**
  - **A tab of this profile** is selected.
  - **Another profile's tab:** the window cross-fades to that profile (no slide: the tab must be selectable at once), then selects the tab if this window has it, or opens its URL.
  - **An archived tab** comes back as a new Today tab with its titles. In the main window it leaves the archive and the session is saved at once. In an extra window (⌘N, nothing saved) the archive keeps it.
  - **Bookmarks, history, Go and Search** open in a new tab (⌘T) or load in the edited tab (⌘L). `mailto:` goes to the Mail app through `NSWorkspace` and never loads in a tab.
- **⌘T no longer creates a blank tab.** It opens the bar, and Esc leaves the window as it was. A profile with no tabs (first launch, a new profile) still gets one blank tab, with the bar open on it.
  - The bar closes on Esc, after a choice, when it loses focus (a click elsewhere), and whenever the window's selected tab or profile changes. A page or a smoke test opening a tab must never leave it hanging.
- **The sidebar address field becomes an address pill:** the selected page's address without `https://`/`www.`, or the placeholder. Clicking it opens the bar in ⌘L mode, as in Arc.
  - This replaces the Plan 1 follow-up "the address field resyncs on blur and Esc": there is no field to resync any more.
- **Commands (spec §6.4):** New Profile, Hide/Show Sidebar, Copy URL, Archive Tab, Bookmark This Page / Remove Bookmark, Clear History…. Split Right / Split Down come with split view (Plan 4).
- **Bookmarks** come in now because the command bar searches them and the importer (Plan 5) needs somewhere to put them. The only UI is Bookmarks › Bookmark This Page (**⇧⌘B**, which toggles to Remove Bookmark) and the matching command. A bookmark manager is recorded for Plan 6. (⌘D stays free for Split Right, spec §6.5.)
- **Search engine setting:** the spec says "Settings", but there is no Settings window yet. A Settings window with one control isn't worth building, so the app menu gets **Search Engine › Google / DuckDuckGo / Brave Search**, saved in `settings` (`searchEngine`). Plan 6's Settings window takes it over (recorded in the plan series).
  - The resolver is no longer passed through `AppDelegate` → `WindowSession` → `WindowState`. Every caller reads `SearchSettings.shared.resolver`, so a change applies at once in every window.
- **Address resolution follow-ups (Plan 1 review):**
  - A real TLD list. IANA's list is generated into `TopLevelDomains.swift` by `scripts/update-tlds.sh`, plus `local`, `localhost`, `test` and `internal`. So `node.js` is a search, `nic.mn` and `монгол.мон` are addresses, and IDN TLDs are checked in punycode.
  - `[::1]:8080` → `http://` (checked with `inet_pton`). `intranet:8080` (one label with a port) → `http://`.
  - A trailing dot works (`example.com.`). Spaces after the host are part of the path (`example.com/a b` → `%20`).
  - `/abs/path` → `file://`. `view-source:` + any address → the source of that address (web and file pages only).
  - `mailto:` (with an `@`) is kept as is. `user@example.com` without a scheme is a search, never `https://user@…`.
  - `SearchEngine` gets its own file.
  - Internal `usun://` pages are **moved to Plan 6** with the error pages: there is no page to show yet.
- **The command bar window:**
  - It is a borderless `NSPanel` (`canBecomeKey`), added as a child window so it moves with the browser window.
  - It is 640 pt wide, centered, with its top a fifth of the way down the window. Its height is computed from the number of rows (no `fittingSize` guesswork).
  - Brand look (spec §5): Midnight Navy panel, navy border, Inter text, rows with the sidebar's selection fill.

## File map

```
Packages/UsunCore/Sources/UsunCore/
  SearchEngine.swift          create: moved out of AddressResolver.swift; displayName, saved setting
  TopLevelDomains.swift       create (generated by scripts/update-tlds.sh)
  AddressResolver.swift       modify: TLDs, IPv6, ports, paths, view-source:, mailto:, isAddress
  SearchText.swift            create: query words, folding, LIKE and FTS5 query helpers
  HistoryStore.swift          create: HistoryEntry, visits, titles, search, clear, prune
  BookmarkStore.swift         create: BookmarkRecord, add/remove/search
  BrowserStore.swift          modify: schema v3, history/bookmarks properties, archived-tab search
  Models.swift                modify: SettingKey.searchEngine
  CommandBarRanker.swift      create: CommandBarCommand/Sources/Item and the ranking
  SmokeConfig.swift           modify: command-bar scenario
Packages/UsunCore/Tests/UsunCoreTests/
  AddressResolverTests.swift  modify   SearchEngineTests.swift  create
  HistoryStoreTests.swift     create   BookmarkStoreTests.swift  create
  BrowserStoreTests.swift     modify   CommandBarRankerTests.swift  create
  SmokeConfigTests.swift      modify
App/Sources/
  SearchSettings.swift        create: the app's search engine choice
  CommandBarModel.swift       create: mode, query, results, row labels
  CommandBarView.swift        create: the SwiftUI bar and rows
  CommandBarPanel.swift       create: CommandBarPanel (NSPanel) and CommandBarController
  WindowState.swift           modify: history/bookmarks, command bar requests, archive/reopen
  WindowSession.swift         modify: no resolver; passes history/bookmarks
  TabViewModel.swift          modify: onPageChange
  BrowserWindowController.swift modify: opens the bar, runs results, bookmark/clear-history actions
  SidebarView.swift           modify: AddressPill instead of the text field
  MainMenu.swift              modify: Search Engine, History, Bookmarks menus
  AppDelegate.swift           modify: no resolver; loads SearchSettings; prunes history
  SmokeRunner.swift           modify: command-bar scenario
scripts/update-tlds.sh        create
scripts/smoke.sh              modify: command-bar run
README.md, docs/superpowers/plans/2026-11-24-usun-browser-01-foundation.md   modify
```

---

### Task 1: SearchEngine in its own file, a real TLD list, and the address follow-ups

**Files:**
- Create: `Packages/UsunCore/Sources/UsunCore/SearchEngine.swift`, `scripts/update-tlds.sh`, `Packages/UsunCore/Sources/UsunCore/TopLevelDomains.swift` (generated), `Packages/UsunCore/Tests/UsunCoreTests/SearchEngineTests.swift`
- Modify: `Packages/UsunCore/Sources/UsunCore/AddressResolver.swift`, `Packages/UsunCore/Sources/UsunCore/Models.swift`, `Packages/UsunCore/Tests/UsunCoreTests/AddressResolverTests.swift`

- [ ] **Step 1: Write the failing tests.** Append these to `AddressResolverTests` (before its closing `}`):

```swift
    func testUnknownTLDBecomesSearch() {
        XCTAssertEqual(searchQuery(resolver.resolve("node.js")), "node.js")
        XCTAssertEqual(searchQuery(resolver.resolve("index.html")), "index.html")
    }

    func testRealTLDsAreAddresses() {
        for host in ["example.io", "usun.dev", "nic.mn", "shop.app"] {
            XCTAssertEqual(resolver.resolve(host)?.absoluteString, "https://" + host, host)
        }
    }

    func testInternationalTLDIsCheckedInPunycode() {
        let url = resolver.resolve("монгол.мон")
        XCTAssertEqual(url?.scheme, "https")
        XCTAssertEqual(url?.host?.hasSuffix(".xn--l1acc"), true, url?.host ?? "nil")
    }

    func testSpecialUseNamesAreAddresses() {
        XCTAssertEqual(resolver.resolve("printer.local")?.absoluteString, "https://printer.local")
        XCTAssertEqual(resolver.resolve("isolation.usun.test/")?.absoluteString, "https://isolation.usun.test/")
    }

    func testIPv6GetsHTTP() {
        XCTAssertEqual(resolver.resolve("[::1]:8080")?.absoluteString, "http://[::1]:8080")
        XCTAssertEqual(resolver.resolve("[2001:db8::1]/x")?.absoluteString, "http://[2001:db8::1]/x")
        XCTAssertEqual(searchQuery(resolver.resolve("[nothex]")), "[nothex]")
    }

    func testTrailingDotIsKept() {
        XCTAssertEqual(resolver.resolve("example.com.")?.absoluteString, "https://example.com.")
    }

    func testSingleLabelWithPortGetsHTTP() {
        XCTAssertEqual(resolver.resolve("intranet:8080")?.absoluteString, "http://intranet:8080")
        XCTAssertEqual(resolver.resolve("intranet:8080/wiki")?.absoluteString, "http://intranet:8080/wiki")
        XCTAssertEqual(searchQuery(resolver.resolve("intranet")), "intranet")
        XCTAssertEqual(searchQuery(resolver.resolve("foo:bar")), "foo:bar")
        XCTAssertEqual(searchQuery(resolver.resolve("intranet:99999")), "intranet:99999")
    }

    func testSpacesAfterTheHostArePartOfThePath() {
        XCTAssertEqual(resolver.resolve("example.com/a b")?.absoluteString, "https://example.com/a%20b")
        XCTAssertEqual(searchQuery(resolver.resolve("example.com is nice")), "example.com is nice")
    }

    func testAbsolutePathBecomesFileURL() {
        XCTAssertEqual(resolver.resolve("/Users/usun/a b.html")?.absoluteString, "file:///Users/usun/a%20b.html")
    }

    func testViewSourceOfATypedAddress() {
        XCTAssertEqual(resolver.resolve("view-source:example.com")?.absoluteString, "view-source:https://example.com")
        XCTAssertEqual(resolver.resolve("view-source:https://a.com/x")?.absoluteString, "view-source:https://a.com/x")
        XCTAssertEqual(resolver.resolve("view-source:javascript:alert(1)")?.host, "www.google.com")
        XCTAssertEqual(resolver.resolve("view-source:hello world")?.host, "www.google.com")
    }

    func testMailto() {
        XCTAssertEqual(resolver.resolve("mailto:hi@usun.dev")?.absoluteString, "mailto:hi@usun.dev")
        XCTAssertEqual(resolver.resolve("mailto:")?.host, "www.google.com")
    }

    func testEmailAddressWithoutSchemeIsSearch() {
        XCTAssertEqual(searchQuery(resolver.resolve("hi@usun.dev")), "hi@usun.dev")
    }

    func testIsAddress() {
        XCTAssertTrue(resolver.isAddress("example.com"))
        XCTAssertTrue(resolver.isAddress(" localhost:3000 "))
        XCTAssertFalse(resolver.isAddress("hello world"))
        XCTAssertFalse(resolver.isAddress("node.js"))
        XCTAssertFalse(resolver.isAddress("   "))
    }
```

Create `Packages/UsunCore/Tests/UsunCoreTests/SearchEngineTests.swift`:

```swift
import XCTest
@testable import UsunCore

final class SearchEngineTests: XCTestCase {
    func testDisplayNames() {
        XCTAssertEqual(SearchEngine.allCases.map(\.displayName), ["Google", "DuckDuckGo", "Brave Search"])
    }

    func testSavedSetting() {
        XCTAssertEqual(SearchEngine(setting: "duckDuckGo"), .duckDuckGo)
        XCTAssertEqual(SearchEngine(setting: "brave"), .brave)
        XCTAssertEqual(SearchEngine(setting: nil), .google, "Google by default (spec §6.4)")
        XCTAssertEqual(SearchEngine(setting: "altavista"), .google)
        XCTAssertEqual(SettingKey.searchEngine, "searchEngine")
    }
}
```

- [ ] **Step 2: Run the tests and check they fail**

Run: `cd Packages/UsunCore && swift test 2>&1 | tail -20`
Expected: build errors (`value of type 'AddressResolver' has no member 'isAddress'`, `displayName`, `init(setting:)`, `SettingKey.searchEngine`).

- [ ] **Step 3: Create `Packages/UsunCore/Sources/UsunCore/SearchEngine.swift`** and delete the `SearchEngine` enum from the top of `AddressResolver.swift`:

```swift
import Foundation

/// The web search used for anything typed that isn't an address: Google by default,
/// DuckDuckGo or Brave Search (spec §6.4). Saved as its raw value (`SettingKey.searchEngine`).
public enum SearchEngine: String, Sendable, CaseIterable {
    case google
    case duckDuckGo
    case brave

    public static let `default` = SearchEngine.google

    /// The engine saved in the settings; Google if none or unknown.
    public init(setting: String?) {
        self = setting.flatMap(SearchEngine.init(rawValue:)) ?? .default
    }

    public var displayName: String {
        switch self {
        case .google: "Google"
        case .duckDuckGo: "DuckDuckGo"
        case .brave: "Brave Search"
        }
    }

    public func searchURL(for query: String) -> URL {
        var components: URLComponents
        switch self {
        case .google: components = URLComponents(string: "https://www.google.com/search")!
        case .duckDuckGo: components = URLComponents(string: "https://duckduckgo.com/")!
        case .brave: components = URLComponents(string: "https://search.brave.com/search")!
        }
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url!
    }
}
```

In `Models.swift`, add to `enum SettingKey` (after `currentProfile`):

```swift
    /// The web search engine (`SearchEngine` raw value).
    public static let searchEngine = "searchEngine"
```

- [ ] **Step 4: Create `scripts/update-tlds.sh`** and make it executable (`chmod +x scripts/update-tlds.sh`):

```bash
#!/bin/bash
# Regenerates Packages/UsunCore/Sources/UsunCore/TopLevelDomains.swift from IANA's list of
# top-level domains. Run it now and then (the list changes a few times a year) and commit
# the result. The app never downloads anything: the list is compiled in.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/Packages/UsunCore/Sources/UsunCore/TopLevelDomains.swift"
SOURCE="https://data.iana.org/TLD/tlds-alpha-by-domain.txt"

LIST="$(curl -fsSL "$SOURCE")"
HEADER="$(printf '%s\n' "$LIST" | head -1)"
VERSION="$(printf '%s\n' "$HEADER" | sed -E 's/^# Version ([0-9]+).*/\1/')"
[[ "$VERSION" =~ ^[0-9]{10}$ ]] || { echo "Unexpected list header: $HEADER" >&2; exit 1; }
NAMES="$(printf '%s\n' "$LIST" | grep -v '^#' | tr 'A-Z' 'a-z')"
COUNT="$(printf '%s\n' "$NAMES" | wc -l | tr -d ' ')"
[ "$COUNT" -gt 1000 ] || { echo "Only $COUNT TLDs in the list: refusing" >&2; exit 1; }
if printf '%s\n' "$NAMES" | grep -Eqv '^[a-z0-9-]+$'; then
  echo "Unexpected characters in the TLD list" >&2
  exit 1
fi

{
  cat <<EOF
// Generated by scripts/update-tlds.sh from $SOURCE
// (version $VERSION). Do not edit by hand.

/// Top-level domains: IANA's list (lowercased; internationalized ones in punycode) plus
/// special-use names people type for machines on their own network.
enum TopLevelDomains {
    static let version = "$VERSION"

    static func contains(_ tld: String) -> Bool {
        all.contains(tld.lowercased())
    }

    static let special: Set<String> = ["local", "localhost", "test", "internal"]

    static let all: Set<String> = Set(iana.split(separator: "\n").map(String.init)).union(special)

    private static let iana = """
EOF
  printf '%s\n' "$NAMES" | sed 's/^/        /'
  cat <<'EOF'
        """
}
EOF
} > "$OUT"
echo "Wrote $COUNT top-level domains (version $VERSION) to $OUT"
```

Run: `scripts/update-tlds.sh`
Expected: `Wrote 14xx top-level domains (version 20261127xx) to …/TopLevelDomains.swift`. Check that `grep -c '^        xn--l1acc$' Packages/UsunCore/Sources/UsunCore/TopLevelDomains.swift` prints `1` and `grep -c '^        js$'` prints `0`.

- [ ] **Step 5: Replace the rest of `AddressResolver.swift`** (everything after the deleted `SearchEngine`) with:

```swift
import Foundation

/// Turns what the user typed in the command bar into a URL to load. In order:
/// - `view-source:` + an address → the source of that address (web and file pages only);
/// - a known scheme typed in full (http, https, file, about, data, mailto) → as is;
/// - `/an/absolute/path` → a file URL;
/// - `[IPv6]`, localhost, IPv4 or `name:port` → http://;
/// - `host.tld` with a real top-level domain (`TopLevelDomains`) → https://; spaces after
///   the host are part of the path;
/// - anything else → a web search with `searchEngine`.
public struct AddressResolver: Sendable {
    public var searchEngine: SearchEngine

    private static let schemes: Set<String> = ["http", "https", "file", "about", "data", "mailto"]
    private static let viewSourcePrefix = "view-source:"

    public init(searchEngine: SearchEngine = .default) {
        self.searchEngine = searchEngine
    }

    /// View Source for the page at `pageURL`: `view-source:` + the URL, for web and file
    /// pages only (nil for a blank page, a source view, data: and other schemes).
    public static func viewSourceURL(for pageURL: String) -> URL? {
        guard let scheme = URL(string: pageURL)?.scheme?.lowercased(),
              ["http", "https", "file"].contains(scheme)
        else { return nil }
        return URL(string: viewSourcePrefix + pageURL)
    }

    public func resolve(_ raw: String) -> URL? {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }
        return Self.address(input) ?? searchEngine.searchURL(for: input)
    }

    /// True when `raw` loads as an address rather than a web search.
    public func isAddress(_ raw: String) -> Bool {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return !input.isEmpty && Self.address(input) != nil
    }

    /// `input` (trimmed, not empty) as an address, or nil if it is a search.
    static func address(_ input: String) -> URL? {
        if input.lowercased().hasPrefix(viewSourcePrefix) {
            let inner = String(input.dropFirst(viewSourcePrefix.count))
            guard let url = address(inner), let scheme = url.scheme?.lowercased(),
                  ["http", "https", "file"].contains(scheme)
            else { return nil }
            return URL(string: viewSourcePrefix + url.absoluteString)
        }
        if let url = withKnownScheme(input) { return url }
        if input.hasPrefix("/"), !input.hasPrefix("//") {
            return URL(fileURLWithPath: input)
        }
        return withoutScheme(input)
    }

    /// "https://example.com/a", "about:blank", "mailto:a@b.c". A scheme that needs more
    /// (a host, an @) and hasn't got it is not an address.
    private static func withKnownScheme(_ input: String) -> URL? {
        guard let colon = input.firstIndex(of: ":") else { return nil }
        let scheme = input[..<colon].lowercased()
        guard schemes.contains(scheme),
              let url = URL(string: input.replacingOccurrences(of: " ", with: "%20"))
        else { return nil }
        switch scheme {
        case "http", "https": return (url.host ?? "").isEmpty ? nil : url
        case "mailto": return input.contains("@") ? url : nil
        default: return url
        }
    }

    /// "example.com/a b", "localhost:3000", "[::1]:8080", "intranet:8080/wiki".
    private static func withoutScheme(_ input: String) -> URL? {
        let end = input.firstIndex(where: { "/?#".contains($0) }) ?? input.endIndex
        let hostAndPort = String(input[..<end])
        guard !hostAndPort.isEmpty, !hostAndPort.contains(where: \.isWhitespace), !hostAndPort.contains("@")
        else { return nil }
        let rest = String(input[end...]).replacingOccurrences(of: " ", with: "%20")
        guard !rest.contains(where: \.isWhitespace), let (host, port) = split(hostAndPort) else { return nil }
        let typed = hostAndPort + rest
        if isIPv6(host) || host.lowercased() == "localhost" || isIPv4(host) || (port != nil && isLabel(host)) {
            return URL(string: "http://" + typed)
        }
        if isDomain(host) {
            return URL(string: "https://" + typed)
        }
        return nil
    }

    /// "example.com:8080" → ("example.com", "8080"); "[::1]:80" → ("[::1]", "80").
    /// nil when there is a port that isn't a number from 1 to 65535.
    private static func split(_ hostAndPort: String) -> (host: String, port: String?)? {
        var host = hostAndPort
        var port: String?
        if hostAndPort.hasPrefix("["), let close = hostAndPort.firstIndex(of: "]") {
            host = String(hostAndPort[...close])
            let after = hostAndPort[hostAndPort.index(after: close)...]
            if !after.isEmpty {
                guard after.hasPrefix(":") else { return nil }
                port = String(after.dropFirst())
            }
        } else if let colon = hostAndPort.firstIndex(of: ":") {
            host = String(hostAndPort[..<colon])
            port = String(hostAndPort[hostAndPort.index(after: colon)...])
        }
        if let port {
            guard !port.isEmpty, port.count <= 5, port.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let number = Int(port), (1...65535).contains(number)
            else { return nil }
        }
        return host.isEmpty ? nil : (host, port)
    }

    private static func isIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { part in
            guard let n = Int(part), part.allSatisfy(\.isNumber) else { return false }
            return (0...255).contains(n)
        }
    }

    /// "[::1]", "[2001:db8::1]".
    private static func isIPv6(_ host: String) -> Bool {
        guard host.hasPrefix("["), host.hasSuffix("]"), host.count > 2 else { return false }
        var address = in6_addr()
        return String(host.dropFirst().dropLast()).withCString { inet_pton(AF_INET6, $0, &address) } == 1
    }

    /// Labels and a real top-level domain. Unicode hosts are checked in their ASCII
    /// (punycode) form: "münchen.de" → "xn--mnchen-3ya.de".
    private static func isDomain(_ host: String) -> Bool {
        guard let ascii = URL(string: "http://" + host)?.host?.lowercased() else { return false }
        var labels = ascii.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if labels.last == "" { labels.removeLast() }  // "example.com." (fully qualified)
        guard labels.count >= 2, let tld = labels.last, TopLevelDomains.contains(tld) else { return false }
        return labels.allSatisfy { isLabel($0, needsLetter: false) }
    }

    /// One DNS label: ASCII letters, digits and inner hyphens (with a letter, for a bare
    /// name like "intranet").
    private static func isLabel(_ label: String, needsLetter: Bool = true) -> Bool {
        guard !label.isEmpty, label.count <= 63, !label.hasPrefix("-"), !label.hasSuffix("-"),
              label.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-") })
        else { return false }
        return !needsLetter || label.contains(where: \.isLetter)
    }
}
```

- [ ] **Step 6: Run the tests and check they pass**

Run: `cd Packages/UsunCore && swift test 2>&1 | grep -E "Executed|error|failed" | head -20`
Expected: `Executed N tests, with 0 failures`. Every older `AddressResolverTests` test still passes: `münchen.de`, `1.5` as a search, the hostless `http:` forms, `javascript:` never returned.

- [ ] **Step 7: Commit**

```bash
git add scripts/update-tlds.sh Packages/UsunCore/Sources/UsunCore/SearchEngine.swift \
  Packages/UsunCore/Sources/UsunCore/TopLevelDomains.swift Packages/UsunCore/Sources/UsunCore/AddressResolver.swift \
  Packages/UsunCore/Sources/UsunCore/Models.swift Packages/UsunCore/Tests/UsunCoreTests/AddressResolverTests.swift \
  Packages/UsunCore/Tests/UsunCoreTests/SearchEngineTests.swift
git commit -m "feat(core): real TLD list, IPv6, ports, paths, view-source: and mailto: in addresses"
```

---

### Task 2: Schema v3 and the history store

**Files:**
- Create: `Packages/UsunCore/Sources/UsunCore/SearchText.swift`, `Packages/UsunCore/Sources/UsunCore/HistoryStore.swift`, `Packages/UsunCore/Tests/UsunCoreTests/HistoryStoreTests.swift`
- Modify: `Packages/UsunCore/Sources/UsunCore/BrowserStore.swift`, `Packages/UsunCore/Tests/UsunCoreTests/BrowserStoreTests.swift`

- [ ] **Step 1: Write the failing tests.** Create `Packages/UsunCore/Tests/UsunCoreTests/HistoryStoreTests.swift`:

```swift
import XCTest
@testable import UsunCore

final class HistoryStoreTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func makeStore() throws -> BrowserStore {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        _ = try store.profilesCreatingDefault()
        try store.insertProfile(ProfileRecord(id: "p-0000work", name: "Work", icon: "💼", color: "#6366ff", position: 1))
        return store
    }

    /// FTS5's own check that the index matches the history table.
    private func assertIndexIsConsistent(_ store: BrowserStore, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNoThrow(try store.database.execute("INSERT INTO history_fts(history_fts) VALUES('integrity-check')"),
                         file: file, line: line)
    }

    func testAVisitIsAddedThenCounted() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "personal", url: "https://usun.dev/", title: "", at: t0)
        try store.history.updateTitle(profileID: "personal", url: "https://usun.dev/", title: "Usun")
        try store.history.recordVisit(profileID: "personal", url: "https://usun.dev/", title: "", at: t0 + 60)

        let entry = try XCTUnwrap(try store.history.entry(profileID: "personal", url: "https://usun.dev/"))
        XCTAssertEqual(entry.visitCount, 2)
        XCTAssertEqual(entry.title, "Usun", "an empty title never replaces a known one")
        XCTAssertEqual(entry.lastVisit, t0 + 60)

        try store.history.recordVisit(profileID: "personal", url: "https://usun.dev/", title: "Usun Home", at: t0 + 120)
        XCTAssertEqual(try store.history.entry(profileID: "personal", url: "https://usun.dev/")?.title, "Usun Home")
        assertIndexIsConsistent(store)
    }

    func testOnlyWebAndFilePagesAreRecorded() throws {
        let store = try makeStore()
        for url in ["about:blank", "data:text/html,hi", "view-source:https://a.com/", "chrome://version", ""] {
            try store.history.recordVisit(profileID: "personal", url: url, title: "X", at: t0)
            XCTAssertNil(try store.history.entry(profileID: "personal", url: url), url)
        }
        try store.history.recordVisit(profileID: "personal", url: "file:///tmp/a.html", title: "A", at: t0)
        XCTAssertNotNil(try store.history.entry(profileID: "personal", url: "file:///tmp/a.html"))
    }

    func testSearchMatchesEveryWordInTitleOrURLAnyCase() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "personal", url: "https://github.com/usun/browser", title: "Usun Browser", at: t0)
        try store.history.recordVisit(profileID: "personal", url: "https://swift.org/", title: "Swift", at: t0 + 1)
        try store.history.recordVisit(profileID: "personal", url: "https://example.com/", title: "Browser news", at: t0 + 2)

        XCTAssertEqual(try store.history.search(profileID: "personal", query: "BROWSER", limit: 10).map(\.url),
                       ["https://example.com/", "https://github.com/usun/browser"], "newest first")
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "browser github", limit: 10).map(\.url),
                       ["https://github.com/usun/browser"])
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "wift", limit: 10).map(\.url),
                       ["https://swift.org/"], "substrings match (trigram index)")
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "nothing-like-this", limit: 10), [])
    }

    func testShortWordsAreMatchedToo() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "personal", url: "https://go.dev/", title: "The Go Programming Language", at: t0)
        try store.history.recordVisit(profileID: "personal", url: "https://swift.org/", title: "Swift", at: t0)
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "go", limit: 10).map(\.url), ["https://go.dev/"])
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "go language", limit: 10).map(\.url),
                       ["https://go.dev/"])
    }

    func testSearchIsPerProfileAndLimited() throws {
        let store = try makeStore()
        for i in 0..<5 {
            try store.history.recordVisit(profileID: "personal", url: "https://a.com/\(i)", title: "Page \(i)", at: t0 + Double(i))
        }
        try store.history.recordVisit(profileID: "p-0000work", url: "https://work.com/", title: "Page work", at: t0)
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "page", limit: 3).map(\.url),
                       ["https://a.com/4", "https://a.com/3", "https://a.com/2"])
        XCTAssertEqual(try store.history.search(profileID: "p-0000work", query: "page", limit: 10).map(\.url),
                       ["https://work.com/"])
    }

    func testSearchFindsTheNewTitleNotTheOld() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "personal", url: "https://a.com/", title: "Loading", at: t0)
        try store.history.updateTitle(profileID: "personal", url: "https://a.com/", title: "Quarterly report")
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "quarterly", limit: 10).count, 1)
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "loading", limit: 10).count, 0)
        assertIndexIsConsistent(store)
    }

    func testQueriesWithQuotesAndWildcardsAreLiteral() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "personal", url: "https://a.com/", title: "He said \"hi\" 100%", at: t0)
        try store.history.recordVisit(profileID: "personal", url: "https://b.com/", title: "Other", at: t0)
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "\"hi\"", limit: 10).map(\.url), ["https://a.com/"])
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "0%", limit: 10).map(\.url), ["https://a.com/"])
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "_", limit: 10), [])
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "AND OR NOT", limit: 10), [])
    }

    func testDeletingAProfileDeletesItsHistory() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "p-0000work", url: "https://work.com/", title: "Work page", at: t0)
        try store.history.recordVisit(profileID: "personal", url: "https://home.com/", title: "Home page", at: t0)
        try store.deleteProfile(id: "p-0000work")
        XCTAssertEqual(try store.history.search(profileID: "p-0000work", query: "page", limit: 10), [])
        XCTAssertEqual(try store.history.search(profileID: "personal", query: "page", limit: 10).count, 1)
        assertIndexIsConsistent(store)
    }

    func testClearAndPrune() throws {
        let store = try makeStore()
        try store.history.recordVisit(profileID: "personal", url: "https://old.com/", title: "Old", at: t0)
        try store.history.recordVisit(profileID: "personal", url: "https://new.com/", title: "New", at: t0 + 1000)
        try store.history.recordVisit(profileID: "p-0000work", url: "https://work.com/", title: "Work", at: t0)

        try store.history.prune(before: t0 + 500)
        XCTAssertNil(try store.history.entry(profileID: "personal", url: "https://old.com/"))
        XCTAssertNil(try store.history.entry(profileID: "p-0000work", url: "https://work.com/"))
        XCTAssertNotNil(try store.history.entry(profileID: "personal", url: "https://new.com/"))

        try store.history.recordVisit(profileID: "p-0000work", url: "https://work.com/", title: "Work", at: t0 + 1000)
        try store.history.clear(profileID: "personal")
        XCTAssertNil(try store.history.entry(profileID: "personal", url: "https://new.com/"))
        XCTAssertNotNil(try store.history.entry(profileID: "p-0000work", url: "https://work.com/"), "other profiles keep theirs")
        assertIndexIsConsistent(store)
        XCTAssertEqual(HistoryStore.retention, 365 * 24 * 3600)
    }
}
```

In `BrowserStoreTests.swift`:
- Rename `testFreshStoreIsAtSchemaVersion2` to `testFreshStoreIsAtSchemaVersion3` and expect `3`.
- In `testSchemaV2RecolorsTheDefaultAmberFirstProfileOnly`, change `XCTAssertEqual(try db.userVersion(), 2)` to `XCTAssertEqual(try db.userVersion(), BrowserStore.schemaVersion)`.
- Add this test after it:

```swift
    func testSchemaV3AddsHistoryAndBookmarksToAV2StoreKeepingItsTabs() throws {
        let db = try Database(path: ":memory:")
        do {
            // A Plan 2B database: schema 2, with a tab and none of the v3 tables.
            let store = try BrowserStore(database: db)
            _ = try store.profilesCreatingDefault()
            try store.replaceOpenTabs(profileID: "personal", with: [tab("a", .today, 0)])
            try db.execute("""
                DROP TRIGGER history_ai; DROP TRIGGER history_ad; DROP TRIGGER history_au;
                DROP TABLE history_fts; DROP TABLE history; DROP TABLE bookmarks;
                """)
            try db.setUserVersion(2)
        }
        let migrated = try BrowserStore(database: db)
        XCTAssertEqual(try db.userVersion(), 3)
        XCTAssertEqual(try migrated.openTabs(profileID: "personal").map(\.id), ["a"])
        try migrated.history.recordVisit(profileID: "personal", url: "https://a.com/", title: "Alpha", at: t0)
        XCTAssertEqual(try migrated.history.search(profileID: "personal", query: "alpha", limit: 5).count, 1)
    }
```

- [ ] **Step 2: Run the tests and check they fail**

Run: `cd Packages/UsunCore && swift test 2>&1 | tail -20`
Expected: build errors: `value of type 'BrowserStore' has no member 'history'`, `cannot find 'HistoryStore' in scope`.

- [ ] **Step 3: Create `Packages/UsunCore/Sources/UsunCore/SearchText.swift`:**

```swift
import Foundation

/// Shared rules for matching what the user typed against titles and URLs.
public enum SearchText {
    /// The words of a query, split on whitespace.
    public static func words(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// `value` folded for comparison: any case, no diacritics ("München" → "munchen").
    public static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// A LIKE pattern for `word` anywhere, with `\` escaping LIKE's own `%`, `_` and `\`.
    static func likePattern(_ word: String) -> String {
        let escaped = word
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        return "%" + escaped + "%"
    }

    /// SQL that requires every word in `title` or `url` (column expressions), as
    /// " AND (title LIKE ? ESCAPE '\' OR url LIKE ? ESCAPE '\')" per word, and its arguments.
    static func likeFilter(_ words: [String], title: String, url: String) -> (sql: String, arguments: [SQLValue]) {
        var sql = ""
        var arguments: [SQLValue] = []
        for word in words {
            sql += " AND (\(title) LIKE ? ESCAPE '\\' OR \(url) LIKE ? ESCAPE '\\')"
            let pattern = likePattern(word)
            arguments += [.text(pattern), .text(pattern)]
        }
        return (sql, arguments)
    }

    /// An FTS5 query requiring every word, each a quoted phrase so that its punctuation
    /// and words like AND or NOT are taken literally.
    static func ftsQuery(_ words: [String]) -> String {
        words.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: " AND ")
    }

    /// Words a trigram index can find: 3 characters or more.
    static func isIndexable(_ word: String) -> Bool {
        word.unicodeScalars.count >= 3
    }
}
```

- [ ] **Step 4: Create `Packages/UsunCore/Sources/UsunCore/HistoryStore.swift`:**

```swift
import Foundation

/// One page a profile visited: its latest title, how often and when it was last visited.
public struct HistoryEntry: Equatable, Sendable, Identifiable {
    public var id: Int64
    public var profileID: String
    public var url: String
    public var title: String
    public var visitCount: Int
    public var lastVisit: Date

    public init(id: Int64, profileID: String, url: String, title: String, visitCount: Int, lastVisit: Date) {
        self.id = id
        self.profileID = profileID
        self.url = url
        self.title = title
        self.visitCount = visitCount
        self.lastVisit = lastVisit
    }
}

/// Each profile's browsing history in `app.sqlite`, searchable by any part of a title or
/// URL (FTS5 trigram index `history_fts`, kept in step by triggers). Use it from the main
/// thread, like `BrowserStore` (it shares its database).
public final class HistoryStore {
    private let database: Database

    /// History older than this is pruned at launch.
    public static let retention: TimeInterval = 365 * 24 * 3600

    init(database: Database) {
        self.database = database
    }

    /// Pages worth remembering (in the history, as bookmarks): http, https and file. Never
    /// about:, data:, view-source: or Chromium's own pages.
    public static func isRecorded(_ url: String) -> Bool {
        guard let scheme = URL(string: url)?.scheme?.lowercased() else { return false }
        return ["http", "https", "file"].contains(scheme)
    }

    /// A visit to `url` at `date`: adds it, or counts one more visit. A non-empty `title`
    /// replaces the saved one; an empty one keeps it.
    public func recordVisit(profileID: String, url: String, title: String, at date: Date) throws {
        guard Self.isRecorded(url) else { return }
        try database.query("""
            INSERT INTO history (profile_id, url, title, visit_count, last_visit) VALUES (?, ?, ?, 1, ?)
            ON CONFLICT(profile_id, url) DO UPDATE SET
              visit_count = visit_count + 1,
              last_visit = excluded.last_visit,
              title = CASE WHEN excluded.title = '' THEN title ELSE excluded.title END
            """, [.text(profileID), .text(url), .text(title), .real(date.timeIntervalSinceReferenceDate)])
    }

    /// The page's title, once it has one (pages get their title after the visit starts).
    public func updateTitle(profileID: String, url: String, title: String) throws {
        guard !title.isEmpty else { return }
        try database.query(
            "UPDATE history SET title = ? WHERE profile_id = ? AND url = ? AND title != ?",
            [.text(title), .text(profileID), .text(url), .text(title)]
        )
    }

    public func entry(profileID: String, url: String) throws -> HistoryEntry? {
        BrowserStore.decode(try database.query(
            "SELECT * FROM history WHERE profile_id = ? AND url = ?", [.text(profileID), .text(url)]
        ), Self.entry).first
    }

    /// The profile's entries containing every word of `query` in their title or URL (any
    /// case), most recently visited first. Words of 3+ characters use the index; shorter
    /// ones are matched with LIKE.
    public func search(profileID: String, query: String, limit: Int) throws -> [HistoryEntry] {
        let words = SearchText.words(query)
        guard !words.isEmpty, limit > 0 else { return [] }
        let indexed = words.filter(SearchText.isIndexable)
        let filter = SearchText.likeFilter(words.filter { !SearchText.isIndexable($0) }, title: "h.title", url: "h.url")
        let rows: [Row]
        if indexed.isEmpty {
            rows = try database.query(
                "SELECT h.* FROM history h WHERE h.profile_id = ?\(filter.sql) ORDER BY h.last_visit DESC, h.id DESC LIMIT ?",
                [.text(profileID)] + filter.arguments + [.integer(Int64(limit))]
            )
        } else {
            rows = try database.query("""
                SELECT h.* FROM history_fts JOIN history h ON h.id = history_fts.rowid
                WHERE history_fts MATCH ? AND h.profile_id = ?\(filter.sql)
                ORDER BY h.last_visit DESC, h.id DESC LIMIT ?
                """, [.text(SearchText.ftsQuery(indexed)), .text(profileID)] + filter.arguments
                    + [.integer(Int64(limit))])
        }
        return BrowserStore.decode(rows, Self.entry)
    }

    /// Forgets the profile's whole history (History › Clear History…).
    public func clear(profileID: String) throws {
        try database.query("DELETE FROM history WHERE profile_id = ?", [.text(profileID)])
    }

    /// Forgets every profile's visits before `date` (at launch: `retention`).
    public func prune(before date: Date) throws {
        try database.query("DELETE FROM history WHERE last_visit < ?", [.real(date.timeIntervalSinceReferenceDate)])
    }

    static func entry(_ row: Row) throws -> HistoryEntry {
        guard let id = row.integer("id") else { throw BrowserStore.UnreadableRow(description: "id is not an integer") }
        return HistoryEntry(
            id: id, profileID: try BrowserStore.text(row, "profile_id"), url: try BrowserStore.text(row, "url"),
            title: try BrowserStore.text(row, "title"), visitCount: try BrowserStore.integer(row, "visit_count"),
            lastVisit: try BrowserStore.date(row, "last_visit")
        )
    }
}
```

- [ ] **Step 5: Schema v3 in `BrowserStore.swift`.**
  - Change `static let schemaVersion = 2` to `3`.
  - Make the row helpers reachable from the other stores. Remove `private` from `struct UnreadableRow`, `static func decode`, `static func text`, `static func integer` and `static func date` (they become internal).
  - Add the store properties and create them in `init`:

```swift
    public let database: Database
    /// Each profile's history (same database).
    public let history: HistoryStore
    /// Each profile's bookmarks (same database).
    public let bookmarks: BookmarkStore
    static let schemaVersion = 3

    public init(database: Database) throws {
        self.database = database
        history = HistoryStore(database: database)
        bookmarks = BookmarkStore(database: database)
        try migrate()
    }
```

(`BookmarkStore` is created in Task 3. For this task only, add a stub at the end of `HistoryStore.swift` so the package builds: `public final class BookmarkStore { init(database: Database) {} }`. Task 3 replaces it.)

  - In `migrate()`, after the `if version < 2 { … }` block, add:

```swift
            if version < 3 {
                try database.execute(Self.historyAndBookmarksSchema)
            }
```

  - Add the schema next to `migrate()`. `IF NOT EXISTS` lets older tests that only lower `user_version` migrate again:

```swift
    /// Schema v3: history (with its full-text index, kept by triggers) and bookmarks, per
    /// profile. ON DELETE CASCADE removes them with their profile; the cascade fires the
    /// delete trigger, so the index stays in step.
    private static let historyAndBookmarksSchema = """
        CREATE TABLE IF NOT EXISTS history (
          id INTEGER PRIMARY KEY,
          profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
          url TEXT NOT NULL,
          title TEXT NOT NULL,
          visit_count INTEGER NOT NULL,
          last_visit REAL NOT NULL,
          UNIQUE (profile_id, url)
        );
        CREATE INDEX IF NOT EXISTS history_by_recency ON history (profile_id, last_visit DESC);
        CREATE VIRTUAL TABLE IF NOT EXISTS history_fts USING fts5(
          title, url, content='history', content_rowid='id', tokenize='trigram'
        );
        CREATE TRIGGER IF NOT EXISTS history_ai AFTER INSERT ON history BEGIN
          INSERT INTO history_fts (rowid, title, url) VALUES (new.id, new.title, new.url);
        END;
        CREATE TRIGGER IF NOT EXISTS history_ad AFTER DELETE ON history BEGIN
          INSERT INTO history_fts (history_fts, rowid, title, url) VALUES ('delete', old.id, old.title, old.url);
        END;
        CREATE TRIGGER IF NOT EXISTS history_au AFTER UPDATE OF title, url ON history BEGIN
          INSERT INTO history_fts (history_fts, rowid, title, url) VALUES ('delete', old.id, old.title, old.url);
          INSERT INTO history_fts (rowid, title, url) VALUES (new.id, new.title, new.url);
        END;
        CREATE TABLE IF NOT EXISTS bookmarks (
          id TEXT PRIMARY KEY,
          profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
          url TEXT NOT NULL,
          title TEXT NOT NULL,
          created REAL NOT NULL,
          UNIQUE (profile_id, url)
        );
        """
```

- [ ] **Step 6: Run the tests and check they pass**

Run: `cd Packages/UsunCore && swift test 2>&1 | grep -E "Executed|error|failed" | head -20`
Expected: `Executed N tests, with 0 failures`.

- [ ] **Step 7: Commit**

```bash
git add Packages/UsunCore
git commit -m "feat(core): schema v3 with per-profile history and its full-text index"
```

---

### Task 3: Bookmarks and archived-tab search

**Files:**
- Create: `Packages/UsunCore/Sources/UsunCore/BookmarkStore.swift`, `Packages/UsunCore/Tests/UsunCoreTests/BookmarkStoreTests.swift`
- Modify: `Packages/UsunCore/Sources/UsunCore/HistoryStore.swift` (remove the stub), `Packages/UsunCore/Sources/UsunCore/BrowserStore.swift`, `Packages/UsunCore/Tests/UsunCoreTests/BrowserStoreTests.swift`

- [ ] **Step 1: Write the failing tests.** Create `Packages/UsunCore/Tests/UsunCoreTests/BookmarkStoreTests.swift`:

```swift
import XCTest
@testable import UsunCore

final class BookmarkStoreTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func makeStore() throws -> BrowserStore {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        _ = try store.profilesCreatingDefault()
        try store.insertProfile(ProfileRecord(id: "p-0000work", name: "Work", icon: "💼", color: "#6366ff", position: 1))
        return store
    }

    private func bookmark(_ url: String, _ title: String, profile: String = "personal", at offset: TimeInterval = 0) -> BookmarkRecord {
        BookmarkRecord(profileID: profile, url: url, title: title, created: t0 + offset)
    }

    func testAddFindAndRemove() throws {
        let store = try makeStore()
        try store.bookmarks.add(bookmark("https://usun.dev/", "Usun"))
        XCTAssertTrue(try store.bookmarks.isBookmarked(profileID: "personal", url: "https://usun.dev/"))
        XCTAssertFalse(try store.bookmarks.isBookmarked(profileID: "p-0000work", url: "https://usun.dev/"))

        try store.bookmarks.remove(profileID: "personal", url: "https://usun.dev/")
        XCTAssertFalse(try store.bookmarks.isBookmarked(profileID: "personal", url: "https://usun.dev/"))
    }

    func testAddingTheSameURLAgainKeepsOneWithTheNewTitle() throws {
        let store = try makeStore()
        try store.bookmarks.add(bookmark("https://usun.dev/", "Old"))
        try store.bookmarks.add(bookmark("https://usun.dev/", "New", at: 10))
        let all = try store.bookmarks.all(profileID: "personal")
        XCTAssertEqual(all.map(\.title), ["New"])
        XCTAssertEqual(all.first?.created, t0, "it keeps its place (created date)")
    }

    func testAllIsNewestFirstAndPerProfile() throws {
        let store = try makeStore()
        try store.bookmarks.add(bookmark("https://a.com/", "A", at: 1))
        try store.bookmarks.add(bookmark("https://b.com/", "B", at: 2))
        try store.bookmarks.add(bookmark("https://w.com/", "W", profile: "p-0000work"))
        XCTAssertEqual(try store.bookmarks.all(profileID: "personal").map(\.title), ["B", "A"])
        XCTAssertEqual(try store.bookmarks.all(profileID: "p-0000work").map(\.title), ["W"])
    }

    func testSearchNeedsEveryWordAndEscapesWildcards() throws {
        let store = try makeStore()
        try store.bookmarks.add(bookmark("https://github.com/usun", "Usun on GitHub", at: 1))
        try store.bookmarks.add(bookmark("https://news.com/", "100% news_today", at: 2))
        XCTAssertEqual(try store.bookmarks.search(profileID: "personal", query: "usun github", limit: 10).map(\.title),
                       ["Usun on GitHub"])
        XCTAssertEqual(try store.bookmarks.search(profileID: "personal", query: "%", limit: 10).map(\.title),
                       ["100% news_today"])
        XCTAssertEqual(try store.bookmarks.search(profileID: "personal", query: "us_n", limit: 10), [], "_ is a literal underscore, not any character")
        XCTAssertEqual(try store.bookmarks.search(profileID: "personal", query: "COM", limit: 1).map(\.title),
                       ["100% news_today"], "newest first, limited")
    }

    func testDeletingAProfileDeletesItsBookmarks() throws {
        let store = try makeStore()
        try store.bookmarks.add(bookmark("https://w.com/", "W", profile: "p-0000work"))
        try store.deleteProfile(id: "p-0000work")
        XCTAssertEqual(try store.bookmarks.all(profileID: "p-0000work"), [])
    }
}
```

Append to `BrowserStoreTests` (it already has the `tab(_:_:_:profile:)` and `record(_:profile:)` helpers):

```swift
    func testSearchArchivedTabsByTitleNameOrURL() throws {
        let store = try storeWithTwoProfiles()
        var named = tab("n", .today, 0)
        named.customTitle = "Quarterly plan"
        var old = tab("o", .today, 1)
        old.lastActive = t0 - 100
        try store.archive([named, old, tab("x", .today, 2)], keepingOpen: [], profileID: "personal")
        try store.archive([record("w", profile: "p-0000work")], keepingOpen: [], profileID: "p-0000work")

        XCTAssertEqual(try store.searchArchivedTabs(profileID: "personal", query: "quarterly", limit: 10).map(\.id), ["n"])
        XCTAssertEqual(try store.searchArchivedTabs(profileID: "personal", query: "example.com title", limit: 10).map(\.id),
                       ["n", "x", "o"], "most recently used first")
        XCTAssertEqual(try store.searchArchivedTabs(profileID: "personal", query: "example", limit: 1).count, 1)
        XCTAssertEqual(try store.searchArchivedTabs(profileID: "personal", query: "  ", limit: 10), [])
        XCTAssertEqual(try store.searchArchivedTabs(profileID: "p-0000work", query: "example", limit: 10).map(\.id), ["w"])
    }

    func testOpenTabsAreNotFoundAsArchived() throws {
        let store = try makeStore()
        try store.replaceOpenTabs(profileID: "personal", with: [tab("open", .today, 0)])
        XCTAssertEqual(try store.searchArchivedTabs(profileID: "personal", query: "example", limit: 10), [])
    }

    func testRemoveArchivedTab() throws {
        let store = try makeStore()
        try store.archive([tab("old", .today, 0)], keepingOpen: [tab("open", .today, 0)], profileID: "personal")
        XCTAssertFalse(try store.removeArchivedTab(id: "open", profileID: "personal"), "only archived tabs")
        XCTAssertFalse(try store.removeArchivedTab(id: "old", profileID: "p-nobody00"))
        XCTAssertTrue(try store.removeArchivedTab(id: "old", profileID: "personal"))
        XCTAssertEqual(try store.archivedTabs(profileID: "personal"), [])
        XCTAssertEqual(try store.openTabs(profileID: "personal").map(\.id), ["open"])
    }
```

(Note: `tab(_:_:_:)` gives every tab the URL `https://example.com/<id>` and title `Title <id>`, so "example.com title" matches all three archived tabs.)

- [ ] **Step 2: Run the tests and check they fail**

Run: `cd Packages/UsunCore && swift test 2>&1 | tail -20`
Expected: build errors: `cannot find 'BookmarkRecord' in scope`, `value of type 'BrowserStore' has no member 'searchArchivedTabs'`.

- [ ] **Step 3: Remove the stub** `BookmarkStore` from the end of `HistoryStore.swift`, and create `Packages/UsunCore/Sources/UsunCore/BookmarkStore.swift`:

```swift
import Foundation

/// A page a profile bookmarked (Bookmarks › Bookmark This Page, or imported in Plan 5).
public struct BookmarkRecord: Equatable, Sendable, Identifiable {
    public var id: String
    public var profileID: String
    public var url: String
    public var title: String
    public var created: Date

    public init(id: String = UUID().uuidString.lowercased(), profileID: String, url: String, title: String, created: Date) {
        self.id = id
        self.profileID = profileID
        self.url = url
        self.title = title
        self.created = created
    }
}

/// Each profile's bookmarks in `app.sqlite`: one per URL. Use it from the main thread.
public final class BookmarkStore {
    private let database: Database

    init(database: Database) {
        self.database = database
    }

    /// Adds a bookmark. If the profile already has one for this URL, that one just takes
    /// the new title (and keeps its id and date).
    public func add(_ bookmark: BookmarkRecord) throws {
        try database.query("""
            INSERT INTO bookmarks (id, profile_id, url, title, created) VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(profile_id, url) DO UPDATE SET title = excluded.title
            """, [.text(bookmark.id), .text(bookmark.profileID), .text(bookmark.url), .text(bookmark.title),
                  .real(bookmark.created.timeIntervalSinceReferenceDate)])
    }

    public func remove(profileID: String, url: String) throws {
        try database.query("DELETE FROM bookmarks WHERE profile_id = ? AND url = ?", [.text(profileID), .text(url)])
    }

    public func isBookmarked(profileID: String, url: String) throws -> Bool {
        !(try database.query(
            "SELECT 1 FROM bookmarks WHERE profile_id = ? AND url = ?", [.text(profileID), .text(url)]
        )).isEmpty
    }

    /// The profile's bookmarks, newest first.
    public func all(profileID: String) throws -> [BookmarkRecord] {
        BrowserStore.decode(try database.query(
            "SELECT * FROM bookmarks WHERE profile_id = ? ORDER BY created DESC, id", [.text(profileID)]
        ), Self.bookmark)
    }

    /// The profile's bookmarks containing every word of `query` in their title or URL,
    /// newest first.
    public func search(profileID: String, query: String, limit: Int) throws -> [BookmarkRecord] {
        let words = SearchText.words(query)
        guard !words.isEmpty, limit > 0 else { return [] }
        let filter = SearchText.likeFilter(words, title: "title", url: "url")
        return BrowserStore.decode(try database.query(
            "SELECT * FROM bookmarks WHERE profile_id = ?\(filter.sql) ORDER BY created DESC, id LIMIT ?",
            [.text(profileID)] + filter.arguments + [.integer(Int64(limit))]
        ), Self.bookmark)
    }

    static func bookmark(_ row: Row) throws -> BookmarkRecord {
        BookmarkRecord(
            id: try BrowserStore.text(row, "id"), profileID: try BrowserStore.text(row, "profile_id"),
            url: try BrowserStore.text(row, "url"), title: try BrowserStore.text(row, "title"),
            created: try BrowserStore.date(row, "created")
        )
    }
}
```

- [ ] **Step 4: Archived-tab search in `BrowserStore.swift`.** Add after `archivedTabs(profileID:)`:

```swift
    /// The profile's archived tabs whose title, name or URL contains every word of
    /// `query` (any case), most recently used first (the command bar).
    public func searchArchivedTabs(profileID: String, query: String, limit: Int) throws -> [TabRecord] {
        let words = SearchText.words(query)
        guard !words.isEmpty, limit > 0 else { return [] }
        let filter = SearchText.likeFilter(words, title: "(title || ' ' || COALESCE(custom_title, ''))", url: "url")
        return Self.decode(try database.query(
            "SELECT * FROM tabs WHERE profile_id = ? AND section = 'archived'\(filter.sql) ORDER BY last_active DESC, id LIMIT ?",
            [.text(profileID)] + filter.arguments + [.integer(Int64(limit))]
        ), Self.tab)
    }

    /// Takes a tab out of the archive: it is being reopened as a new tab. False if the
    /// profile has no such archived tab.
    @discardableResult
    public func removeArchivedTab(id: String, profileID: String) throws -> Bool {
        try database.query(
            "DELETE FROM tabs WHERE id = ? AND profile_id = ? AND section = 'archived'", [.text(id), .text(profileID)]
        )
        return database.changes == 1
    }
```

- [ ] **Step 5: Run the tests and check they pass**

Run: `cd Packages/UsunCore && swift test 2>&1 | grep -E "Executed|error|failed" | head -20`
Expected: `Executed N tests, with 0 failures`.

- [ ] **Step 6: Commit**

```bash
git add Packages/UsunCore
git commit -m "feat(core): per-profile bookmarks and archived-tab search"
```

### Task 4: The command bar ranker

**Files:**
- Create: `Packages/UsunCore/Sources/UsunCore/CommandBarRanker.swift`, `Packages/UsunCore/Tests/UsunCoreTests/CommandBarRankerTests.swift`

- [ ] **Step 1: Write the failing tests.** Create `Packages/UsunCore/Tests/UsunCoreTests/CommandBarRankerTests.swift`:

```swift
import XCTest
@testable import UsunCore

final class CommandBarRankerTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let ranker = CommandBarRanker(resolver: AddressResolver(searchEngine: .google))

    private func tab(_ id: String, _ title: String, _ url: String, profile: String = "personal",
                     section: TabSection = .today, age: TimeInterval = 0) -> TabRecord {
        TabRecord(id: id, profileID: profile, section: section, url: url, title: title,
                  lastActive: now - age, created: now - age)
    }

    private func visit(_ id: Int64, _ title: String, _ url: String, count: Int = 1, age: TimeInterval = 0) -> HistoryEntry {
        HistoryEntry(id: id, profileID: "personal", url: url, title: title, visitCount: count, lastVisit: now - age)
    }

    private func ids(_ items: [CommandBarItem]) -> [String] { items.map(\.id) }

    func testEmptyQueryShowsThisProfilesTabsMostRecentFirst() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("a", "A", "https://a.com/", age: 50), tab("b", "B", "https://b.com/", age: 10),
                                      tab("c", "C", "https://c.com/", age: 20)]
        sources.excludedTabID = "c"
        sources.history = [visit(1, "A", "https://a.com/")]
        XCTAssertEqual(ids(ranker.results(for: "  ", in: sources, now: now)), ["tab:b", "tab:a"])
    }

    func testGroupsComeInSpecOrderWithSearchLast() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("t", "Swift tab", "https://t.com/")]
        sources.otherProfileTabs = [tab("o", "Swift other", "https://o.com/", profile: "p-0000work")]
        sources.archivedTabs = [tab("r", "Swift archived", "https://r.com/", section: .archived)]
        sources.bookmarks = [BookmarkRecord(id: "k", profileID: "personal", url: "https://k.com/", title: "Swift mark", created: now)]
        sources.history = [visit(7, "Swift history", "https://h.com/")]
        let items = ranker.results(for: "swift", in: sources, now: now)
        XCTAssertEqual(ids(items).dropLast(), ["tab:t", "tab:o", "archived:r", "bookmark:k", "history:7"])
        guard case .search(let query, let url)? = items.last else { return XCTFail("no search row: \(items)") }
        XCTAssertEqual(query, "swift")
        XCTAssertEqual(url.host, "www.google.com")
    }

    func testAnAddressGoesFirstAndHasNoSearchRow() {
        var sources = CommandBarSources()
        sources.history = [visit(1, "GitHub repo", "https://github.com/usun/browser")]
        let items = ranker.results(for: "github.com", in: sources, now: now)
        XCTAssertEqual(ids(items), ["go:https://github.com", "history:1"])
    }

    func testAURLShownAsATabIsNotRepeatedLower() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("t", "Usun", "https://www.usun.dev/")]
        sources.bookmarks = [BookmarkRecord(id: "k", profileID: "personal", url: "http://usun.dev", title: "Usun", created: now)]
        sources.history = [visit(1, "Usun", "https://usun.dev/"), visit(2, "Usun docs", "https://usun.dev/docs")]
        XCTAssertEqual(ids(ranker.results(for: "usun", in: sources, now: now)).dropLast(), ["tab:t", "history:2"])
    }

    func testEveryWordMustMatchInAnyOrder() {
        var sources = CommandBarSources()
        sources.history = [visit(1, "Swift Forums", "https://forums.swift.org/"), visit(2, "Swift", "https://swift.org/")]
        XCTAssertEqual(ids(ranker.results(for: "forums swift", in: sources, now: now)).dropLast(), ["history:1"])
        XCTAssertEqual(ids(ranker.results(for: "swift nothing", in: sources, now: now)).count, 1, "only the search row")
    }

    func testBetterMatchesComeFirstWithinAGroup() {
        var sources = CommandBarSources()
        sources.history = [
            visit(1, "Learn about Taylorswift", "https://music.com/x"),   // inside a title word
            visit(2, "Programming in Swift", "https://books.com/y"),        // a title word starts with it
            visit(3, "Swift.org", "https://swift.org/"),                    // the title starts with it
        ]
        XCTAssertEqual(ids(ranker.results(for: "swi", in: sources, now: now)).dropLast(),
                       ["history:3", "history:2", "history:1"])
    }

    func testMoreVisitsAndRecentVisitsRankHigher() {
        var sources = CommandBarSources()
        sources.history = [
            visit(1, "Docs old", "https://a.com/docs", count: 1, age: 60 * 86_400),
            visit(2, "Docs often", "https://b.com/docs", count: 15, age: 60 * 86_400),
            visit(3, "Docs today", "https://c.com/docs", count: 1, age: 60),
        ]
        XCTAssertEqual(ids(ranker.results(for: "docs", in: sources, now: now)).dropLast(),
                       ["history:3", "history:2", "history:1"])
    }

    func testEachGroupIsLimited() {
        var sources = CommandBarSources()
        sources.history = (1...10).map { visit(Int64($0), "Page \($0)", "https://a.com/\($0)") }
        let history = ranker.results(for: "page", in: sources, now: now).filter { if case .history = $0 { true } else { false } }
        XCTAssertEqual(history.count, ranker.limits.history)
    }

    func testDiacriticsAndCaseAreIgnored() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("m", "München Wetter", "https://wetter.de/")]
        XCTAssertEqual(ids(ranker.results(for: "MUNCHEN", in: sources, now: now)).first, "tab:m")
    }

    func testTheEditedTabIsNotOffered() {
        var sources = CommandBarSources()
        sources.currentProfileTabs = [tab("e", "Swift", "https://swift.org/"), tab("f", "Swift Forums", "https://forums.swift.org/")]
        sources.excludedTabID = "e"
        XCTAssertEqual(ids(ranker.results(for: "swift", in: sources, now: now)).dropLast(), ["tab:f"])
    }

    func testCommandsMatchWordStartsAndKeywords() {
        var sources = CommandBarSources()
        sources.commands = [
            CommandBarCommand(id: "new-profile", title: "New Profile", keywords: ["create", "add"], shortcut: "⇧⌘N"),
            CommandBarCommand(id: "toggle-sidebar", title: "Hide Sidebar", keywords: ["sidebar"], shortcut: "⌘S"),
        ]
        XCTAssertEqual(ids(ranker.results(for: "new pro", in: sources, now: now)).first, "command:new-profile")
        XCTAssertEqual(ids(ranker.results(for: "create", in: sources, now: now)).first, "command:new-profile")
        XCTAssertEqual(ids(ranker.results(for: "side", in: sources, now: now)).first, "command:toggle-sidebar")
        XCTAssertEqual(ids(ranker.results(for: "ofile", in: sources, now: now)), ["search:https://www.google.com/search?q=ofile"],
                       "the middle of a word doesn't find a command")
    }

    func testDisplayURL() {
        XCTAssertEqual(CommandBarRanker.displayURL("https://www.usun.dev/"), "usun.dev")
        XCTAssertEqual(CommandBarRanker.displayURL("http://localhost:3000/a"), "localhost:3000/a")
        XCTAssertEqual(CommandBarRanker.displayURL("file:///tmp/a.html"), "file:///tmp/a.html")
    }
}
```

- [ ] **Step 2: Run the tests and check they fail**

Run: `cd Packages/UsunCore && swift test 2>&1 | tail -20`
Expected: build errors (`cannot find 'CommandBarRanker' in scope`).

- [ ] **Step 3: Create `Packages/UsunCore/Sources/UsunCore/CommandBarRanker.swift`:**

```swift
import Foundation

/// A command the command bar can run (spec §6.4). The app decides which ones are
/// available now and their titles ("Hide Sidebar" or "Show Sidebar").
public struct CommandBarCommand: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    /// Other words that find it.
    public let keywords: [String]
    /// Its menu shortcut, shown at the right of its row ("⌘S"), or "".
    public let shortcut: String

    public init(id: String, title: String, keywords: [String] = [], shortcut: String = "") {
        self.id = id
        self.title = title
        self.keywords = keywords
        self.shortcut = shortcut
    }
}

/// What the command bar searches for one query, gathered by the app.
public struct CommandBarSources: Sendable {
    /// The shown profile's open tabs (this window's).
    public var currentProfileTabs: [TabRecord] = []
    /// The other profiles' open tabs.
    public var otherProfileTabs: [TabRecord] = []
    /// The shown profile's archived tabs matching the query.
    public var archivedTabs: [TabRecord] = []
    public var bookmarks: [BookmarkRecord] = []
    public var history: [HistoryEntry] = []
    public var commands: [CommandBarCommand] = []
    /// The tab being edited (⌘L): never offered as a tab to switch to.
    public var excludedTabID: String?

    public init() {}
}

/// One row of the command bar.
public enum CommandBarItem: Equatable, Sendable, Identifiable {
    case command(CommandBarCommand)
    /// An open tab; its `profileID` tells whether it is in another profile.
    case openTab(TabRecord)
    case archivedTab(TabRecord)
    case bookmark(BookmarkRecord)
    case history(HistoryEntry)
    /// "Go to" the address typed.
    case go(URL)
    /// "Search <engine> for" what was typed.
    case search(query: String, url: URL)

    public var id: String {
        switch self {
        case .command(let command): "command:\(command.id)"
        case .openTab(let tab): "tab:\(tab.id)"
        case .archivedTab(let tab): "archived:\(tab.id)"
        case .bookmark(let bookmark): "bookmark:\(bookmark.id)"
        case .history(let entry): "history:\(entry.id)"
        case .go(let url): "go:\(url.absoluteString)"
        case .search(_, let url): "search:\(url.absoluteString)"
        }
    }
}

/// Orders what the command bar shows for a query (spec §6.4). For a non-empty query:
/// "Go to" (if it is an address), matching commands, this profile's open tabs, other
/// profiles' open tabs, archived tabs, bookmarks, history, then "Search" (if it is not
/// an address). Every word must match a title or address; within a group the better
/// match (and the more recent or frequent use) comes first. A URL already shown as an
/// open tab isn't repeated lower down. An empty query shows this profile's open tabs.
public struct CommandBarRanker: Sendable {
    public struct Limits: Sendable {
        public var commands = 3
        public var currentTabs = 6
        public var otherTabs = 3
        public var archived = 3
        public var bookmarks = 4
        public var history = 6
        public var emptyQueryTabs = 8
    }

    public var resolver: AddressResolver
    public var limits = Limits()

    public init(resolver: AddressResolver) {
        self.resolver = resolver
    }

    public func results(for query: String, in sources: CommandBarSources, now: Date) -> [CommandBarItem] {
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = SearchText.words(input).map(SearchText.fold)
        let tabs = sources.currentProfileTabs.filter { $0.id != sources.excludedTabID }
        guard !words.isEmpty else {
            return tabs.sorted { $0.lastActive > $1.lastActive }.prefix(limits.emptyQueryTabs).map { .openTab($0) }
        }

        let tabScore: (TabRecord) -> Int? = { tab in
            Self.score(words, title: tab.displayTitle, url: tab.url).map { $0 + Self.recency(tab.lastActive, now: now) }
        }
        let current = Array(Self.ranked(tabs, tabScore).prefix(limits.currentTabs))
        let others = Array(Self.ranked(sources.otherProfileTabs.filter { $0.id != sources.excludedTabID }, tabScore)
            .prefix(limits.otherTabs))
        var seen = Set((current + others).map { Self.key($0.url) })
        // Keeps the best `limit` items whose URL isn't shown yet, and marks theirs as shown.
        func fresh<T>(_ ranked: [T], url: (T) -> String, limit: Int) -> [T] {
            var kept: [T] = []
            for item in ranked where kept.count < limit {
                if seen.insert(Self.key(url(item))).inserted { kept.append(item) }
            }
            return kept
        }
        let archived = fresh(Self.ranked(sources.archivedTabs, tabScore), url: \.url, limit: limits.archived)
        let bookmarks = fresh(Self.ranked(sources.bookmarks) { bookmark in
            Self.score(words, title: bookmark.title, url: bookmark.url)
        }, url: \.url, limit: limits.bookmarks)
        let history = fresh(Self.ranked(sources.history) { entry in
            Self.score(words, title: entry.title, url: entry.url)
                .map { $0 + min(entry.visitCount, 20) + Self.recency(entry.lastVisit, now: now) }
        }, url: \.url, limit: limits.history)
        let commands = sources.commands.filter { Self.matches(words, $0) }.prefix(limits.commands)

        let address = resolver.isAddress(input) ? resolver.resolve(input) : nil
        var items: [CommandBarItem] = []
        if let address { items.append(.go(address)) }
        items += commands.map(CommandBarItem.command)
        items += current.map(CommandBarItem.openTab) + others.map(CommandBarItem.openTab)
        items += archived.map(CommandBarItem.archivedTab)
        items += bookmarks.map(CommandBarItem.bookmark)
        items += history.map(CommandBarItem.history)
        if address == nil, let url = resolver.resolve(input) {
            items.append(.search(query: input, url: url))
        }
        return items
    }

    /// A URL as people read it: without "https://", "http://", "www." and a final "/".
    public static func displayURL(_ url: String) -> String {
        var text = url
        for prefix in ["https://", "http://"] where text.lowercased().hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            break
        }
        if text.lowercased().hasPrefix("www.") { text = String(text.dropFirst(4)) }
        if text.hasSuffix("/") { text.removeLast() }
        return text
    }

    /// Two URLs with the same key are the same page for the command bar.
    static func key(_ url: String) -> String {
        SearchText.fold(displayURL(url))
    }

    /// How well every (folded) word matches; nil if a word matches neither the title nor
    /// the address. Per word: the start of the title or address 40, the start of a title
    /// word 25, of an address word 15, inside the title 10, inside the address 8.
    static func score(_ words: [String], title: String, url: String) -> Int? {
        let title = SearchText.fold(title)
        let address = SearchText.fold(displayURL(url))
        let titleWords = title.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let addressWords = address.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        var total = 0
        for word in words {
            if title.hasPrefix(word) || address.hasPrefix(word) {
                total += 40
            } else if titleWords.contains(where: { $0.hasPrefix(word) }) {
                total += 25
            } else if addressWords.contains(where: { $0.hasPrefix(word) }) {
                total += 15
            } else if title.contains(word) {
                total += 10
            } else if address.contains(word) {
                total += 8
            } else {
                return nil
            }
        }
        return total
    }

    /// Recent use: within a day 20, a week 10, a month 5.
    static func recency(_ date: Date, now: Date) -> Int {
        let age = now.timeIntervalSince(date)
        if age < 86_400 { return 20 }
        if age < 7 * 86_400 { return 10 }
        if age < 30 * 86_400 { return 5 }
        return 0
    }

    /// The items that match, best first (equal scores keep their order).
    static func ranked<T>(_ items: [T], _ score: (T) -> Int?) -> [T] {
        items.enumerated()
            .compactMap { index, item in score(item).map { (index: index, item: item, score: $0) } }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
            .map { $0.item }
    }

    /// A command matches when every word starts a word of its title or keywords.
    static func matches(_ words: [String], _ command: CommandBarCommand) -> Bool {
        let names = ([command.title] + command.keywords).flatMap {
            SearchText.fold($0).split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        }
        return words.allSatisfy { word in names.contains { $0.hasPrefix(word) } }
    }
}
```

- [ ] **Step 4: Run the tests and check they pass**

Run: `cd Packages/UsunCore && swift test 2>&1 | grep -E "Executed|error|failed" | head -20`
Expected: `Executed N tests, with 0 failures`.

- [ ] **Step 5: Commit**

```bash
git add Packages/UsunCore
git commit -m "feat(core): command bar ranking: groups in spec order, word matching, recency"
```

---

### Task 5: The search engine setting in the app

**Files:**
- Create: `App/Sources/SearchSettings.swift`
- Modify: `App/Sources/AppDelegate.swift`, `App/Sources/WindowSession.swift`, `App/Sources/WindowState.swift`, `App/Sources/MainMenu.swift`

- [ ] **Step 1: Create `App/Sources/SearchSettings.swift`:**

```swift
import Foundation
import UsunCore

/// The web search engine: one choice for the whole app (app menu › Search Engine), kept
/// in the settings table. Every window reads `resolver`, so a change applies at once.
final class SearchSettings: ObservableObject {
    static let shared = SearchSettings()

    @Published private(set) var engine: SearchEngine = .default
    private var store: BrowserStore?

    var resolver: AddressResolver { AddressResolver(searchEngine: engine) }

    /// Reads the saved choice (once the store is open).
    func load(from store: BrowserStore) {
        self.store = store
        engine = SearchEngine(setting: (try? store.setting(SettingKey.searchEngine)) ?? nil)
    }

    func choose(_ engine: SearchEngine) {
        self.engine = engine
        do {
            try store?.setSetting(SettingKey.searchEngine, to: engine.rawValue)
        } catch {
            NSLog("Usun: could not save the search engine: %@", "\(error)")
        }
    }
}
```

- [ ] **Step 2: Stop passing the resolver around.**
- `WindowState.swift`:
  - Replace the stored property `let resolver: AddressResolver` with `var resolver: AddressResolver { SearchSettings.shared.resolver }`.
  - Remove the `resolver: AddressResolver,` init parameter and the `self.resolver = resolver` line.
- `WindowSession.swift`:
  - Delete `let resolver: AddressResolver`, the `resolver: AddressResolver,` parameters of `init?` and `makeState`, and `self.resolver = resolver`.
  - Delete every `resolver: resolver` argument (in the two `makeState` calls and the three `WindowState(...)` calls).
- `AppDelegate.swift`:
  - Delete `private let resolver = AddressResolver(searchEngine: .google)` and the `resolver: resolver,` arguments in `openMainWindow` and `usunNewWindow`.
  - After `DevToolsSettings.shared.load(from: opened.store)`, add `SearchSettings.shared.load(from: opened.store)`.
  - Add the menu action and its checkmark:

```swift
    /// App menu › Search Engine (the item's tag is a SearchEngine.allCases index).
    @objc func usunChooseSearchEngine(_ sender: NSMenuItem) {
        guard SearchEngine.allCases.indices.contains(sender.tag) else { return }
        SearchSettings.shared.choose(SearchEngine.allCases[sender.tag])
    }
```

and, in `validateMenuItem`, before `default:`:

```swift
        case #selector(usunChooseSearchEngine(_:)):
            item.state = SearchEngine.allCases.firstIndex(of: SearchSettings.shared.engine) == item.tag ? .on : .off
            return true
```

- [ ] **Step 3: The menu.** In `MainMenu.swift`, add `import UsunCore` under `import AppKit`. In the app menu, right after `app.addItem(item("About Usun Browser", …))` and its separator, add:

```swift
        let search = NSMenu(title: "Search Engine")
        for (index, engine) in SearchEngine.allCases.enumerated() {
            let choice = item(engine.displayName, #selector(AppDelegate.usunChooseSearchEngine(_:)), "")
            choice.tag = index
            search.addItem(choice)
        }
        let searchItem = NSMenuItem(title: "Search Engine", action: nil, keyEquivalent: "")
        searchItem.submenu = search
        app.addItem(searchItem)
        app.addItem(.separator())
```

- [ ] **Step 4: Build and check**

Run: `make build 2>&1 | grep -E "error|warning: unused" | head; echo "exit $?"`
Expected: no errors. (`grep -rn "resolver: resolver" App/Sources` prints nothing.)

- [ ] **Step 5: Smoke test** (nothing visible changed, nothing may break)

Run: `make smoke 2>&1 | tail -2`
Expected: `SMOKE PASS`.

- [ ] **Step 6: Commit**

```bash
git add App/Sources
git commit -m "feat(app): Search Engine menu (Google, DuckDuckGo, Brave Search), saved"
```

---

### Task 6: Record history; bookmark and clear-history actions

**Files:**
- Modify: `App/Sources/TabViewModel.swift`, `App/Sources/WindowState.swift`, `App/Sources/WindowSession.swift`, `App/Sources/AppDelegate.swift`, `App/Sources/BrowserWindowController.swift`, `App/Sources/MainMenu.swift`

- [ ] **Step 1: Tabs report page changes.** In `TabViewModel.swift`, add after `onWantsViewSource`:

```swift
    /// The tab's state changed: the Bool is true when it shows a different page from the
    /// last one reported (a visit, for the history).
    var onPageChange: ((TabViewModel, Bool) -> Void)?
    /// The last page reported as a visit.
    private var visitedURL = ""
```

and at the end of `tabDidChangeState(_:)`, after the `isCrashed` line:

```swift
        let isNewPage = !tab.url.isEmpty && tab.url != visitedURL
        if isNewPage { visitedURL = tab.url }
        onPageChange?(self, isNewPage)
```

- [ ] **Step 2: `WindowState` records visits and owns the bookmark and history actions.**
  - Add the properties after `let profile: UBProfileContext`:

```swift
    /// The profile's history and bookmarks (every window has them, extra windows too).
    let history: HistoryStore?
    let bookmarks: BookmarkStore?
```

  - Add the init parameters after `store: BrowserStore?,`, and assign them in the body:

```swift
        history: HistoryStore? = nil,
        bookmarks: BookmarkStore? = nil,
```

```swift
        self.history = history
        self.bookmarks = bookmarks
```

  - In `register(_:)`, add:

```swift
        model.onPageChange = { [weak self] model, isNewPage in
            self?.recordHistory(model, isNewPage: isNewPage)
        }
```

  - Add these methods. Put the public ones under a new `// MARK: History and bookmarks` above `// MARK: Saving and archiving`, and `recordHistory` in `// MARK: Private`:

```swift
    // MARK: History and bookmarks

    /// Whether the tab's page is bookmarked in this profile.
    func isBookmarked(_ id: String) -> Bool {
        guard let bookmarks, let url = models[id]?.url else { return false }
        return (try? bookmarks.isBookmarked(profileID: profileRecord.id, url: url)) ?? false
    }

    /// ⇧⌘B: bookmarks the tab's page, or removes its bookmark (web and file pages only).
    func toggleBookmark(_ id: String) {
        guard let bookmarks, let model = models[id], HistoryStore.isRecorded(model.url) else { return }
        do {
            if try bookmarks.isBookmarked(profileID: profileRecord.id, url: model.url) {
                try bookmarks.remove(profileID: profileRecord.id, url: model.url)
            } else {
                try bookmarks.add(BookmarkRecord(
                    profileID: profileRecord.id, url: model.url, title: model.displayTitle, created: now()
                ))
            }
        } catch {
            NSLog("Usun: could not change the bookmark: %@", "\(error)")
        }
    }

    /// History › Clear History… (after the window asked): forgets this profile's history.
    func clearHistory() {
        do {
            try history?.clear(profileID: profileRecord.id)
        } catch {
            NSLog("Usun: could not clear the history: %@", "\(error)")
        }
    }
```

```swift
    /// A tab showed a page: a new page is a visit (its title isn't known yet: CEF still
    /// reports the previous page's for a moment); once the page has loaded, its title.
    private func recordHistory(_ model: TabViewModel, isNewPage: Bool) {
        guard let history, !isShuttingDown, let tab = model.tab else { return }
        do {
            if isNewPage {
                try history.recordVisit(profileID: profileRecord.id, url: tab.url, title: "", at: now())
            }
            if !tab.isLoading {
                try history.updateTitle(profileID: profileRecord.id, url: tab.url, title: tab.title)
            }
        } catch {
            NSLog("Usun: could not save history: %@", "\(error)")
        }
    }
```

- [ ] **Step 3: Pass the stores in.** In `WindowSession.makeState`:
  - Each of the three `WindowState(...)` calls gets `history: profiles.store.history, bookmarks: profiles.store.bookmarks` after its `store:` argument.
  - The extra-window branch becomes:

```swift
        guard isSaved else {
            return WindowState(profileRecord: record, profile: context, store: nil,
                               history: profiles.store.history, bookmarks: profiles.store.bookmarks)
        }
```

- [ ] **Step 4: Prune at launch.** In `AppDelegate.openFirstWindowIfReady`, after `SearchSettings.shared.load(from: opened.store)`:

```swift
        do {
            try opened.store.history.prune(before: Date().addingTimeInterval(-HistoryStore.retention))
        } catch {
            NSLog("Usun: could not prune the history: %@", "\(error)")
        }
```

- [ ] **Step 5: Window actions.** In `BrowserWindowController.swift`, add to the menu actions:

```swift
    /// ⇧⌘B: bookmarks the selected page, or removes its bookmark.
    @objc func usunToggleBookmark(_ sender: Any?) {
        if let id = state.selectedID { state.toggleBookmark(id) }
    }

    /// History › Clear History…: asks, then forgets the shown profile's history.
    @objc func usunClearHistory(_ sender: Any?) {
        confirmClearHistory()
    }

    func confirmClearHistory() {
        guard let window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Clear the history of “\(session.currentProfile.name)”?"
        alert.informativeText = "The pages you visited in this profile will no longer be suggested. "
            + "Open and archived tabs, bookmarks and site data stay."
        let clear = alert.addButton(withTitle: "Clear History")
        clear.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        let state = self.state
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { state.clearHistory() }
        }
    }
```

and in `validateMenuItem`, before `default:`:

```swift
        case #selector(usunToggleBookmark(_:)):
            item.title = state.selectedID.map(state.isBookmarked) == true ? "Remove Bookmark" : "Bookmark This Page"
            return tab.map { HistoryStore.isRecorded($0.url) } ?? false
        case #selector(usunClearHistory(_:)):
            return window?.attachedSheet == nil
```

- [ ] **Step 6: Menus.** In `MainMenu.swift`, between the View menu and the Tab menu, add:

```swift
        let history = submenu(in: main, title: "History")
        history.addItem(item("Clear History…", #selector(BrowserWindowController.usunClearHistory(_:)), ""))

        let bookmarks = submenu(in: main, title: "Bookmarks")
        bookmarks.addItem(item("Bookmark This Page", #selector(BrowserWindowController.usunToggleBookmark(_:)), "b", [.command, .shift]))
```

Add `⇧⌘B` to the shortcut list in the `MainMenu` doc comment (browser conventions).

- [ ] **Step 7: Build, then check by hand that visits are recorded**

Run: `make build 2>&1 | grep -E "error" | head`. Expected: nothing.
Run: `make run`, visit two sites, quit, then `sqlite3 ~/Library/Application\ Support/Usun\ Browser/app.sqlite "SELECT visit_count, title, url FROM history ORDER BY last_visit DESC LIMIT 5"`.
Expected: rows for the pages with their real titles (no `about:blank`). The automated check comes in Task 8.

- [ ] **Step 8: Smoke test and commit**

Run: `make smoke 2>&1 | tail -2`. Expected: `SMOKE PASS`.

```bash
git add App/Sources
git commit -m "feat(app): record history per profile; bookmark this page; clear history"
```

---

### Task 7: The command bar

**Files:**
- Create: `App/Sources/CommandBarModel.swift`, `App/Sources/CommandBarView.swift`, `App/Sources/CommandBarPanel.swift`
- Modify: `App/Sources/WindowState.swift`, `App/Sources/BrowserWindowController.swift`, `App/Sources/SidebarView.swift`

- [ ] **Step 1: Create `App/Sources/CommandBarModel.swift`:**

```swift
import AppKit
import UsunCore

/// How the command bar was opened: ⌘T opens what you pick in a new tab; ⌘L (or a click
/// on the address) loads it in the selected tab.
enum CommandBarMode {
    case newTab
    case editCurrent
}

/// Ids of the commands the command bar offers (spec §6.4; splits come with split view).
enum CommandBarCommandID {
    static let newProfile = "new-profile"
    static let toggleSidebar = "toggle-sidebar"
    static let copyURL = "copy-url"
    static let archiveTab = "archive-tab"
    static let bookmark = "bookmark"
    static let clearHistory = "clear-history"
}

/// How one result row looks.
struct CommandBarRowLabel {
    enum Icon {
        case symbol(String)
        case favicon(NSImage)
        case emoji(String)
    }

    let icon: Icon
    let title: String
    let subtitle: String
    let badge: String
}

/// The command bar of one window: what was typed, the ranked results and the selected
/// row. Each change of the query gathers this window's open tabs, the other profiles'
/// open tabs and the shown profile's archived tabs, bookmarks and history, and ranks them
/// (`CommandBarRanker`). The window controller carries out the chosen result.
final class CommandBarModel: ObservableObject {
    let mode: CommandBarMode
    /// The tab ⌘L edits (nil for ⌘T).
    let editedTabID: String?

    @Published var query: String {
        didSet { if query != oldValue { refresh() } }
    }
    @Published private(set) var items: [CommandBarItem] = []
    @Published var selectedIndex = 0

    /// A result was chosen (Return or a click).
    var onChoose: ((CommandBarItem) -> Void)?
    /// Esc.
    var onCancel: (() -> Void)?

    static let archivedCandidates = 20
    static let bookmarkCandidates = 20
    static let historyCandidates = 100

    private let session: WindowSession
    private let commands: [CommandBarCommand]

    /// `editing` is the selected tab for ⌘L, nil for ⌘T.
    init(session: WindowSession, editing: TabViewModel?, commands: [CommandBarCommand]) {
        self.session = session
        self.commands = commands
        mode = editing == nil ? .newTab : .editCurrent
        editedTabID = editing?.id
        let url = editing?.url ?? ""
        query = url == "about:blank" ? "" : url
        refresh()
    }

    func moveSelection(by offset: Int) {
        guard !items.isEmpty else { return }
        selectedIndex = min(max(selectedIndex + offset, 0), items.count - 1)
    }

    func chooseSelected() {
        choose(at: selectedIndex)
    }

    func choose(at index: Int) {
        guard items.indices.contains(index) else { return }
        onChoose?(items[index])
    }

    func cancel() {
        onCancel?()
    }

    func label(for item: CommandBarItem) -> CommandBarRowLabel {
        switch item {
        case .command(let command):
            return CommandBarRowLabel(icon: .symbol(Self.symbol(forCommand: command.id)), title: command.title,
                                      subtitle: "", badge: command.shortcut)
        case .openTab(let tab):
            let address = CommandBarRanker.displayURL(tab.url)
            if tab.profileID == session.current.profileRecord.id {
                let favicon = session.current.model(tab.id)?.favicon
                return CommandBarRowLabel(icon: favicon.map { .favicon($0) } ?? .symbol("globe"),
                                          title: tab.displayTitle, subtitle: address, badge: "Switch to Tab")
            }
            let profile = session.profiles.profile(tab.profileID)
            return CommandBarRowLabel(icon: .emoji(profile?.icon ?? "•"), title: tab.displayTitle,
                                      subtitle: address, badge: profile?.name ?? "Other Profile")
        case .archivedTab(let tab):
            return CommandBarRowLabel(icon: .symbol("archivebox"), title: tab.displayTitle,
                                      subtitle: CommandBarRanker.displayURL(tab.url), badge: "Archived")
        case .bookmark(let bookmark):
            let address = CommandBarRanker.displayURL(bookmark.url)
            return CommandBarRowLabel(icon: .symbol("bookmark"), title: bookmark.title.isEmpty ? address : bookmark.title,
                                      subtitle: address, badge: "Bookmark")
        case .history(let entry):
            let address = CommandBarRanker.displayURL(entry.url)
            return CommandBarRowLabel(icon: .symbol("clock"), title: entry.title.isEmpty ? address : entry.title,
                                      subtitle: address, badge: "")
        case .go(let url):
            return CommandBarRowLabel(icon: .symbol("arrow.up.right"),
                                      title: "Go to \(CommandBarRanker.displayURL(url.absoluteString))",
                                      subtitle: "", badge: mode == .newTab ? "New Tab" : "")
        case .search(let query, _):
            return CommandBarRowLabel(icon: .symbol("magnifyingglass"),
                                      title: "Search \(SearchSettings.shared.engine.displayName) for “\(query)”",
                                      subtitle: "", badge: "")
        }
    }

    // MARK: Private

    private func refresh() {
        let state = session.current
        let profileID = state.profileRecord.id
        let store = session.profiles.store
        var sources = CommandBarSources()
        sources.currentProfileTabs = state.list.all
        sources.excludedTabID = editedTabID
        sources.commands = commands
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            sources.otherProfileTabs = otherProfileTabs()
            do {
                sources.archivedTabs = try store.searchArchivedTabs(
                    profileID: profileID, query: trimmed, limit: Self.archivedCandidates
                )
                sources.bookmarks = try store.bookmarks.search(
                    profileID: profileID, query: trimmed, limit: Self.bookmarkCandidates
                )
                sources.history = try store.history.search(
                    profileID: profileID, query: trimmed, limit: Self.historyCandidates
                )
            } catch {
                NSLog("Usun: the command bar could not search: %@", "\(error)")
            }
        }
        items = CommandBarRanker(resolver: SearchSettings.shared.resolver).results(for: query, in: sources, now: Date())
        selectedIndex = 0
    }

    /// Every other profile's open tabs: live, if this window has shown that profile;
    /// otherwise as saved.
    private func otherProfileTabs() -> [TabRecord] {
        let currentID = session.current.profileRecord.id
        return session.profiles.profiles.filter { $0.id != currentID }.flatMap { profile -> [TabRecord] in
            if let state = session.states[profile.id] { return state.list.all }
            return (try? session.profiles.store.openTabs(profileID: profile.id)) ?? []
        }
    }

    private static func symbol(forCommand id: String) -> String {
        switch id {
        case CommandBarCommandID.newProfile: "person.crop.circle.badge.plus"
        case CommandBarCommandID.toggleSidebar: "sidebar.left"
        case CommandBarCommandID.copyURL: "link"
        case CommandBarCommandID.archiveTab: "archivebox"
        case CommandBarCommandID.bookmark: "bookmark"
        case CommandBarCommandID.clearHistory: "clock.arrow.circlepath"
        default: "command"
        }
    }
}
```

- [ ] **Step 2: Create `App/Sources/CommandBarView.swift`:**

```swift
import SwiftUI
import UsunCore

/// The command bar: the field, then up to 8 visible result rows (spec §6.4). ↑/↓ choose,
/// Return opens, Esc closes. Its height is computed (`height(rows:)`) so the panel can
/// be sized exactly.
struct CommandBarView: View {
    @ObservedObject var model: CommandBarModel
    @FocusState private var focused: Bool

    static let width: CGFloat = 640
    static let fieldHeight: CGFloat = 52
    static let rowHeight: CGFloat = 40
    static let rowSpacing: CGFloat = 2
    static let listPadding: CGFloat = 6
    static let visibleRows = 8
    static let radius: CGFloat = 14

    static func listHeight(rows: Int) -> CGFloat {
        let shown = CGFloat(min(rows, visibleRows))
        return shown * rowHeight + max(shown - 1, 0) * rowSpacing + 2 * listPadding
    }

    /// The whole bar's height with `rows` results.
    static func height(rows: Int) -> CGFloat {
        rows == 0 ? fieldHeight : fieldHeight + 1 + listHeight(rows: rows)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(Theme.muted)
                TextField("Search or enter address", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(Theme.ui(17))
                    .foregroundColor(Theme.foreground)
                    .focused($focused)
                    .onSubmit { model.chooseSelected() }
                    .onExitCommand { model.cancel() }
                    .onKeyPress(.upArrow) {
                        model.moveSelection(by: -1)
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        model.moveSelection(by: 1)
                        return .handled
                    }
            }
            .padding(.horizontal, 16)
            .frame(height: Self.fieldHeight)

            if !model.items.isEmpty {
                Rectangle().fill(Theme.hairline).frame(height: 1)
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: Self.rowSpacing) {
                            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                                CommandBarRow(label: model.label(for: item), isSelected: index == model.selectedIndex)
                                    .id(item.id)
                                    .onTapGesture { model.choose(at: index) }
                            }
                        }
                        .padding(Self.listPadding)
                    }
                    .frame(height: Self.listHeight(rows: model.items.count))
                    .onChange(of: model.selectedIndex) {
                        if model.items.indices.contains(model.selectedIndex) {
                            proxy.scrollTo(model.items[model.selectedIndex].id)
                        }
                    }
                }
            }
        }
        .frame(width: Self.width)
        .background(RoundedRectangle(cornerRadius: Self.radius, style: .continuous).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: Self.radius, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        // The panel has just become key: focus the field on the next turn. With ⌘L's
        // address in it, the field selects all of it, so typing replaces it.
        .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

private struct CommandBarRow: View {
    let label: CommandBarRowLabel
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(label.title)
                    .font(Theme.ui(13, .medium))
                    .foregroundColor(Theme.foreground)
                    .lineLimit(1)
                if !label.subtitle.isEmpty {
                    Text(label.subtitle)
                        .font(Theme.ui(11))
                        .foregroundColor(Theme.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if !label.badge.isEmpty {
                Text(label.badge)
                    .font(Theme.ui(11, .medium))
                    .foregroundColor(Theme.muted)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: CommandBarView.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
                .fill(isSelected ? Theme.selectionFill : Color.clear)
        )
        .contentShape(Rectangle())
    }

    @ViewBuilder private var icon: some View {
        switch label.icon {
        case .symbol(let name):
            Image(systemName: name).font(.system(size: 13)).foregroundColor(Theme.muted)
        case .favicon(let image):
            Image(nsImage: image).resizable().interpolation(.high).frame(width: 16, height: 16)
        case .emoji(let emoji):
            Text(emoji).font(.system(size: 14))
        }
    }
}
```

- [ ] **Step 3: Create `App/Sources/CommandBarPanel.swift`:**

```swift
import AppKit
import Combine
import SwiftUI

/// The command bar's window: borderless, transparent around the SwiftUI bar, able to
/// become key (borderless windows can't by default).
final class CommandBarPanel: NSPanel {
    var onCancel: (() -> Void)?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: CommandBarView.width, height: CommandBarView.fieldHeight),
                   styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Esc when the field doesn't take it.
    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

/// Shows one command bar over a browser window: a child window (it moves with the
/// window), 640 pt wide, centered, its top a fifth of the way down, as tall as its rows.
/// It closes on Esc, after a choice, when it loses focus, or when the owner calls close().
final class CommandBarController: NSObject, NSWindowDelegate {
    let model: CommandBarModel
    var onClose: (() -> Void)?

    private let panel = CommandBarPanel()
    private weak var parent: NSWindow?
    private var itemsSink: AnyCancellable?
    private var isClosed = false

    init(model: CommandBarModel, parent: NSWindow) {
        self.model = model
        self.parent = parent
        super.init()
        let hosting = NSHostingView(rootView: CommandBarView(model: model))
        hosting.sizingOptions = []  // fit() decides the size
        panel.contentView = hosting
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }
        model.onCancel = { [weak self] in self?.close() }
        itemsSink = model.$items.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.fit() }
        }
    }

    /// True while the bar has the keyboard.
    var isKey: Bool { panel.isKeyWindow }

    func show() {
        guard let parent, !isClosed else { return }
        fit(rows: model.items.count)
        parent.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
    }

    /// Closes the bar. If it had the keyboard, the browser window gets it back.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        let hadKeyboard = panel.isKeyWindow
        itemsSink = nil
        model.onCancel = nil
        model.onChoose = nil
        panel.onCancel = nil
        panel.delegate = nil
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        if hadKeyboard, let parent, parent.isVisible { parent.makeKey() }
        onClose?()
    }

    func windowDidResignKey(_ notification: Notification) {
        close()  // a click elsewhere
    }

    private func fit(rows: Int? = nil) {
        guard let parent, !isClosed else { return }
        let height = CommandBarView.height(rows: rows ?? model.items.count)
        let frame = parent.frame
        let top = frame.maxY - max(60, frame.height * 0.2)
        panel.setFrame(NSRect(x: frame.midX - CommandBarView.width / 2, y: top - height,
                              width: CommandBarView.width, height: height), display: true)
        panel.invalidateShadow()
    }
}
```

- [ ] **Step 4: `WindowState`: command bar requests, archiving one tab, reopening an archived tab.**
  - Delete `@Published private(set) var addressFocusRequest = 0` and `focusAddressField()`.
  - Replace `newTabForTyping()` with:

```swift
    /// The window opens its command bar (⌘T, ⌘L, a click on the address, a new profile).
    var onCommandBarRequest: ((CommandBarMode) -> Void)?

    func requestCommandBar(_ mode: CommandBarMode) {
        guard !isShuttingDown else { return }
        onCommandBarRequest?(mode)
    }

    /// A profile with no tabs: one blank tab, with the command bar open on it.
    func newTabForTyping() {
        guard newTab() != nil else { return }
        requestCommandBar(.editCurrent)
    }
```

  - Add after `reopenClosedTab()`:

```swift
    /// The command bar's Archive Tab: archives the tab now (as idle archiving does).
    func archiveTab(_ id: String) {
        guard !isShuttingDown, list.contains(id: id) else { return }
        archive([id])
    }

    /// An archived tab chosen in the command bar: a new Today tab with its URL and names,
    /// selected. The main window takes it out of the archive and saves at once; an extra
    /// window (nothing saved) leaves the archive as it is.
    func reopenArchived(_ record: TabRecord) {
        guard !isShuttingDown, record.profileID == profileRecord.id else { return }
        if let store {
            do {
                try store.removeArchivedTab(id: record.id, profileID: profileRecord.id)
            } catch {
                NSLog("Usun: could not take a tab out of the archive: %@", "\(error)")
                return
            }
        }
        var reopened = record
        reopened.id = TabRecord.newID()
        reopened.lastActive = now()
        let model = TabViewModel(record: reopened)
        register(model)
        list.add(reopened)
        select(model.id)
        saveNow()
    }
```

(`TabList.add` puts it in Today whatever its section was.)

- [ ] **Step 5: `BrowserWindowController`: open the bar, close it when the window changes, carry out the choice.**
  - The empty panel's button: in `init`, change `session?.current.newTabForTyping()` to `session?.current.requestCommandBar(.newTab)`.
  - Add the property: `private(set) var commandBar: CommandBarController?`
  - In `bind(_:)`:
    - inside `if let old = boundState, old !== state {`, add `old.onCommandBarRequest = nil`;
    - after `state.onSelectionChange = …`, add `state.onCommandBarRequest = { [weak self] mode in self?.showCommandBar(mode) }`;
    - as the method's first line, add `commandBar?.close()` (a profile switch closes it).
  - As the first line of `show(_:)`, add `commandBar?.close()` (the selection changed).
  - As the first line of `windowWillClose(_:)`, add `commandBar?.close()`.
  - Change the two menu actions:

```swift
    @objc func usunNewTab(_ sender: Any?) { showCommandBar(.newTab) }
    @objc func usunOpenLocation(_ sender: Any?) { showCommandBar(.editCurrent) }
```

  - Add the command bar section before `// MARK: Menu actions`:

```swift
    // MARK: Command bar

    /// ⌘T (`.newTab`) or ⌘L (`.editCurrent`: the selected tab; with none, like ⌘T).
    func showCommandBar(_ mode: CommandBarMode) {
        guard let window, window.attachedSheet == nil, !state.isShuttingDown else { return }
        commandBar?.close()
        let editing = mode == .editCurrent ? state.selected : nil
        let model = CommandBarModel(session: session, editing: editing, commands: availableCommands())
        let bar = CommandBarController(model: model, parent: window)
        model.onChoose = { [weak self, weak model] item in
            guard let self, let model else { return }
            self.choose(item, mode: model.mode, editedTabID: model.editedTabID)
        }
        bar.onClose = { [weak self, weak bar] in
            if let self, self.commandBar === bar { self.commandBar = nil }
        }
        commandBar = bar
        bar.show()
    }

    private func availableCommands() -> [CommandBarCommand] {
        var commands = [
            CommandBarCommand(id: CommandBarCommandID.newProfile, title: "New Profile",
                              keywords: ["create", "add"], shortcut: "⇧⌘N"),
            CommandBarCommand(id: CommandBarCommandID.toggleSidebar,
                              title: state.sidebarVisible ? "Hide Sidebar" : "Show Sidebar",
                              keywords: ["sidebar", "toggle"], shortcut: "⌘S"),
        ]
        if let selected = state.selected {
            if selected.url != "about:blank" {
                commands.append(CommandBarCommand(id: CommandBarCommandID.copyURL, title: "Copy URL",
                                                  keywords: ["link", "address"]))
            }
            if HistoryStore.isRecorded(selected.url) {
                commands.append(CommandBarCommand(
                    id: CommandBarCommandID.bookmark,
                    title: state.isBookmarked(selected.id) ? "Remove Bookmark" : "Bookmark This Page",
                    keywords: ["bookmark", "star", "save"], shortcut: "⇧⌘B"
                ))
            }
            commands.append(CommandBarCommand(id: CommandBarCommandID.archiveTab, title: "Archive Tab",
                                              keywords: ["close"]))
        }
        commands.append(CommandBarCommand(id: CommandBarCommandID.clearHistory, title: "Clear History…",
                                          keywords: ["delete", "forget", "erase"]))
        return commands
    }

    private func choose(_ item: CommandBarItem, mode: CommandBarMode, editedTabID: String?) {
        commandBar?.close()
        switch item {
        case .command(let command):
            run(command.id)
        case .openTab(let record):
            showTab(record)
        case .archivedTab(let record):
            state.reopenArchived(record)
            focusPageSoon()
        case .bookmark(let bookmark):
            open(bookmark.url, mode: mode, editedTabID: editedTabID)
        case .history(let entry):
            open(entry.url, mode: mode, editedTabID: editedTabID)
        case .go(let url), .search(_, let url):
            open(url.absoluteString, mode: mode, editedTabID: editedTabID)
        }
    }

    /// A tab chosen in the command bar. Another profile's tab: the window cross-fades to
    /// that profile first, then selects it (or opens its URL if this window hasn't got it).
    private func showTab(_ record: TabRecord) {
        if record.profileID != state.profileRecord.id {
            var switched = false
            withAnimation(Theme.crossFade) { switched = session.switchTo(record.profileID) }
            guard switched else { return }
        }
        if state.model(record.id) != nil {
            state.select(record.id)
        } else if let url = URL(string: record.url) {
            state.newTab(url: url)
        }
        focusPageSoon()
    }

    /// Loads `address` in the edited tab (⌘L) or a new tab (⌘T). mailto: goes to the Mail
    /// app instead of a tab.
    private func open(_ address: String, mode: CommandBarMode, editedTabID: String?) {
        guard let url = URL(string: address) else { return }
        if url.scheme?.lowercased() == "mailto" {
            NSWorkspace.shared.open(url)
            return
        }
        if mode == .editCurrent, let id = editedTabID, let tab = state.model(id)?.tab, !tab.isClosed {
            tab.loadURL(url.absoluteString)
        } else {
            state.newTab(url: url)
        }
        focusPageSoon()
    }

    private func run(_ commandID: String) {
        switch commandID {
        case CommandBarCommandID.newProfile:
            onNewProfile?()
        case CommandBarCommandID.toggleSidebar:
            state.sidebarVisible.toggle()
        case CommandBarCommandID.copyURL:
            guard let url = state.selected?.url else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url, forType: .string)
        case CommandBarCommandID.archiveTab:
            if let id = state.selectedID { state.archiveTab(id) }
        case CommandBarCommandID.bookmark:
            if let id = state.selectedID { state.toggleBookmark(id) }
        case CommandBarCommandID.clearHistory:
            confirmClearHistory()
        default:
            break
        }
    }

    /// After the bar has let go of the keyboard, hand it to the page.
    private func focusPageSoon() {
        DispatchQueue.main.async { [weak self] in self?.state.selected?.tab?.focusPage() }
    }
```

- [ ] **Step 6: The address pill.** In `SidebarView.swift`:
  - Delete `@State private var address = ""` and `@FocusState private var addressFocused: Bool`.
  - Delete the whole `TextField("Search or enter address", …)` block, with its modifiers down to `.onExitCommand { … }`, and put this in its place:

```swift
            AddressPill(url: selected?.url ?? "") { state.requestCommandBar(.editCurrent) }
```

  - Change `NewTabRow { state.newTabForTyping() }` to `NewTabRow { state.requestCommandBar(.newTab) }`.
  - Delete the modifiers `.onAppear { syncAddress() … }`, `.onChange(of: state.selectedID) { syncAddress() }`, `.onChange(of: selected?.url) { … }`, `.onChange(of: addressFocused) { … }` and `.onChange(of: state.addressFocusRequest) { … }`. Also delete the methods `syncAddress()` and `submitAddress()`.
  - Add the view (after `ProfileTitleRow`):

```swift
/// The selected tab's address as people read it (no https://, no www.), or the
/// placeholder for a new tab. Clicking it opens the command bar to edit it (⌘L), as in Arc.
struct AddressPill: View {
    let url: String
    let onEdit: () -> Void

    @State private var hovering = false

    private var isBlank: Bool { url.isEmpty || url == "about:blank" }

    var body: some View {
        Button(action: onEdit) {
            HStack(spacing: 0) {
                Text(isBlank ? "Search or enter address" : CommandBarRanker.displayURL(url))
                    .font(Theme.ui(13))
                    .foregroundColor(isBlank ? Theme.muted : Theme.foreground)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.white.opacity(hovering ? 0.10 : 0.06))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isBlank ? "Search or enter address (⌘L)" : "\(url) (⌘L to edit)")
        .onHover { hovering = $0 }
    }
}
```

- [ ] **Step 7: Build**

Run: `make build 2>&1 | grep -E "error" | head`
Expected: nothing. Then `grep -rn "addressFocusRequest\|focusAddressField\|submitAddress" App/Sources` prints nothing.

- [ ] **Step 8: Smoke test** (the profiles run creates a profile with no tabs, so the bar opens there and must close once the run opens a tab, leaving no stray window)

Run: `make smoke 2>&1 | tail -2`
Expected: `SMOKE PASS`.

- [ ] **Step 9: Try it** with `make run`:
- ⌘T, type `swift`, then ↑/↓ and Return. Esc closes it without a new tab.
- ⌘L shows the address selected; typing replaces it.
- Click the address pill.
- Click outside the bar: it closes.

- [ ] **Step 10: Commit**

```bash
git add App/Sources
git commit -m "feat(app): the command bar (⌘T / ⌘L): tabs, archive, bookmarks, history, commands"
```

---

### Task 8: End-to-end: the command-bar smoke scenario

**Files:**
- Modify: `Packages/UsunCore/Sources/UsunCore/SmokeConfig.swift`, `Packages/UsunCore/Tests/UsunCoreTests/SmokeConfigTests.swift`, `App/Sources/SmokeRunner.swift`, `scripts/smoke.sh`

- [ ] **Step 1: Write the failing test.** Append to `SmokeConfigTests`:

```swift
    func testParsesCommandBarScenario() throws {
        var env = full
        env["USUN_SMOKE_SCENARIO"] = "command-bar"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .commandBar)
    }
```

Run: `cd Packages/UsunCore && swift test 2>&1 | tail -5`. Expected: build error (`type 'SmokeConfig.Scenario' has no member 'commandBar'`).

- [ ] **Step 2: The scenario.** In `SmokeConfig.swift`:
  - Add `command-bar` to the list in the doc comment at the top of the file.
  - Add the case after `devtoolsDock`:

```swift
        /// Load `url` (title `expectedTitle`), then tab-two.html in the same tab. Both visits
        /// must be in the history with their titles; ⌘T's command bar must find `url` as a
        /// history result for "smoke", and choosing it must open it in a new tab and close
        /// the bar.
        case commandBar = "command-bar"
```

Run the tests again. Expected: `0 failures`.

- [ ] **Step 3: `SmokeRunner`.** In `check()`, add `case .commandBar: checkCommandBarStep(selected, title: title)` to the switch. Add the method after `checkDockStep` (it reuses the `dockStep` counter and `firstTabID`):

```swift
    /// command-bar: smoke.html, then tab-two.html in the same tab; both visits reach the
    /// history with their titles. ⌘T's bar finds smoke.html (no longer open) as history
    /// for "smoke"; choosing it opens it in a new tab and closes the bar.
    private func checkCommandBarStep(_ selected: TabViewModel, title: String) {
        guard let controller = window?.windowController as? BrowserWindowController else {
            return fail("no browser window controller")
        }
        let history = session.profiles.store.history
        let profileID = state.profileRecord.id
        switch dockStep {
        case 0:
            guard title == config.expectedTitle else { return }
            firstTabID = selected.id
            selected.tab?.loadURL(secondPageURL.absoluteString)
        case 1:
            guard title == "Usun Tab Two", !selected.isLoading else { return }
            // The titles arrive after the visits: wait for both.
            let first = try? history.entry(profileID: profileID, url: config.url.absoluteString)
            let second = try? history.entry(profileID: profileID, url: secondPageURL.absoluteString)
            guard first?.title == config.expectedTitle, second?.title == "Usun Tab Two" else { return }
            controller.showCommandBar(.newTab)
            controller.commandBar?.model.query = "smoke"
        case 2:
            guard let bar = controller.commandBar else { return fail("the command bar closed by itself") }
            guard bar.isKey else { return }
            let index = bar.model.items.firstIndex {
                if case .history(let entry) = $0 { return entry.url == config.url.absoluteString }
                return false
            }
            guard let index else {
                return fail("“smoke” did not find smoke.html in the history: \(bar.model.items.map(\.id))")
            }
            bar.model.choose(at: index)
        case 3:
            guard state.list.all.count == 2, selected.id != firstTabID, title == config.expectedTitle else { return }
            guard controller.commandBar == nil else { return fail("the command bar stayed open") }
            finish(ok: true)
            return
        default:
            return
        }
        NSLog("Usun smoke: command-bar step \(dockStep) done")
        dockStep += 1
    }
```

- [ ] **Step 4: `scripts/smoke.sh`.**
  - Add to the header list: `#   command-bar  visits are saved in the history with their titles; ⌘T's command bar finds a page that is no longer open and opens it in a new tab`.
  - Mention `command-bar` in the `SMOKE_ONLY=` list.
  - Before `echo "SMOKE PASS"`, add:

```bash
if want command-bar; then
  run_app command-bar smoke.html command-bar "Usun Smoke OK" "$WORK/command-bar" smoke.html
  # Both pages are in the first profile's history, with their titles, once each.
  visits=$(sqlite3 "$WORK/command-bar/app.sqlite" "SELECT count(*) FROM history WHERE profile_id = 'personal' AND ((url LIKE '%/smoke.html' AND title = 'Usun Smoke OK') OR (url LIKE '%/tab-two.html' AND title = 'Usun Tab Two'))")
  if [ "$visits" != 2 ]; then
    echo "Expected 2 history entries with titles, found $visits (command-bar)" >&2
    sqlite3 "$WORK/command-bar/app.sqlite" "SELECT * FROM history" >&2
    exit 1
  fi
fi
```

- [ ] **Step 5: Run it**

Run: `make build && SMOKE_ONLY=command-bar scripts/smoke.sh 2>&1 | tail -4`
Expected: `PASS: command-bar` and `SMOKE PASS`.

Prove that it can fail: temporarily change the query `"smoke"` to `"zzz"` and run again. Expected: `Smoke result is not ok (command-bar)` with "did not find smoke.html" in the log. Then put `"smoke"` back.

- [ ] **Step 6: The whole suite**

Run: `make test 2>&1 | grep Executed | tail -1 && make smoke 2>&1 | tail -1`
Expected: `… with 0 failures`, then `SMOKE PASS`.

- [ ] **Step 7: Commit**

```bash
git add Packages/UsunCore App/Sources/SmokeRunner.swift scripts/smoke.sh
git commit -m "test(smoke): command bar finds a visited page in the history and opens it"
```

---

### Task 9: README, plan series and manual checks

**Files:**
- Modify: `README.md`, `docs/superpowers/plans/2026-11-24-usun-browser-01-foundation.md`

- [ ] **Step 1: README.**
  - Status block:

```markdown
> Status: early development (plan 3 of 7: command bar, history and bookmarks). Profiles
> with their own logins and cookies, switched from the sidebar like Usun Terminal's; Pinned
> and Today tabs that are saved and restored; a command bar (⌘T / ⌘L) that finds open and
> archived tabs, bookmarks and history.
```

  - Shortcut table:
    - Change `| **Tabs** | New tab |` to `| **Tabs** | New tab (command bar) |`.
    - Change `| **Page** | Address field | <kbd>⌘</kbd><kbd>L</kbd> |` to `| **Page** | Edit address (command bar) | <kbd>⌘</kbd><kbd>L</kbd> · click the address |`.
    - Add after it `| | Bookmark page | <kbd>⌘</kbd><kbd>⇧</kbd><kbd>B</kbd> |`.
    - Before the **Windows** rows, add `| **Command bar** | Choose · open · close | <kbd>↑</kbd>/<kbd>↓</kbd> · <kbd>Return</kbd> · <kbd>Esc</kbd> |`.
  - Change "(they'll be searchable from the command bar)" to "(find them again in the command bar)".
  - In "How it works", add after the profile bullet: "- History (kept for a year), bookmarks and archived tabs are stored per Profile in `app.sqlite` and searched with SQLite full-text search; History › Clear History… forgets a profile's history. The search engine (Google, DuckDuckGo or Brave Search) is in the app menu."

- [ ] **Step 2: Plan series.** In `docs/superpowers/plans/2026-11-24-usun-browser-01-foundation.md`:
  - Row 3: change `| 3 | Command bar, history and bookmarks |` to `| 3 | Command bar, history and bookmarks (plan 2026-11-27-usun-browser-03-command-bar.md, done) |`.
  - Row 4: append `**Shortcut clash:** ⇧⌘D is DevTools' Toggle Dock since Plan 2B, but spec §6.5 wants it for Split Down; give Toggle Dock another key when building splits. Add the Split Right / Split Down commands to the command bar (CommandBarCommandID).`
  - Row 5: append `Imported bookmarks go through BookmarkStore.add; imported history needs a bulk HistoryStore insert that keeps visit counts and times.`
  - Row 6: append `A Settings window (the search engine moves there from the app menu; archive hours; language); internal usun:// pages (moved here from Plan 3, with the error pages); a bookmark manager (rename, delete, imported folders).`

- [ ] **Step 3: Full check**

Run: `make test 2>&1 | grep Executed | tail -1 && make smoke 2>&1 | tail -1`
Expected: `… with 0 failures`, then `SMOKE PASS` (nine runs, command-bar last).

- [ ] **Step 4: Commit**

```bash
git add README.md docs/superpowers/plans/2026-11-24-usun-browser-01-foundation.md
git commit -m "docs: command bar shortcuts in README; Plan 3 done"
```

- [ ] **Step 5: Manual checks** (for the human, with `make run`):
1. **⌘T:**
   - The bar opens centered over the window in the brand colors.
   - Type a word from an open tab's title: "Switch to Tab" is first, and Return selects it.
   - Esc closes the bar and adds no tab.
2. **⌘L / address pill:**
   - The selected address is shown and selected. Type `github.com` + Return: it loads in the same tab.
   - Type words + Return on "Search Google for …": the search loads in the same tab.
3. **History:**
   - Visit a few sites, close their tabs, then ⌘T and type part of a title: they come back as history rows.
   - History › Clear History… asks first, then they are gone. Another profile's history is untouched.
4. **Profiles:** in profile 2, ⌘T and type a word from a tab open in profile 1. The row shows profile 1's icon and name, and choosing it switches to profile 1 on that tab.
5. **Archive:**
   - Click Clear on the Today divider, then ⌘T and type a cleared tab's title: it shows as "Archived".
   - Choosing it brings it back in Today. It no longer shows as Archived.
6. **Bookmarks:**
   - ⇧⌘B on a page; the Bookmarks menu then says Remove Bookmark.
   - ⌘T finds the page as "Bookmark" once its tab is closed.
7. **Search engine:** app menu › Search Engine › DuckDuckGo, then search from ⌘T: DuckDuckGo opens. The choice survives a relaunch.
8. **Addresses:** `node.js` searches; `localhost:3000`, `[::1]:8080` and `/Users/<you>` open as addresses; `mailto:someone@example.com` opens Mail.
9. **Commands:** ⌘T, `hide` → Hide Sidebar; `copy` → Copy URL (paste it somewhere); `new pro` → the New Profile sheet.
10. **New profile:** create one. It starts with a blank tab and the bar open on it.

## Self-review notes

- **Spec §6.4 coverage:**
  - floating centered panel: Task 7;
  - ⌘T new-tab mode and ⌘L edit mode: Task 7;
  - ranking order 1–6: Task 4, with "Go to" first for addresses (a recorded decision);
  - commands: Task 7, except the splits (Plan 4);
  - search engines and setting: Tasks 1 and 5;
  - ↑/↓/Return/Esc: Task 7.
- **§6.2:** archived tabs are searchable (Tasks 3 and 7).
- **§8:** history and bookmarks are in `app.sqlite` with FTS5 (Task 2).
- **Plan 1 address follow-ups:** done in Task 1, except `usun://` (moved to Plan 6, recorded).
- **Type names used across tasks:**
  - `HistoryStore.isRecorded`, `CommandBarRanker.displayURL`;
  - `CommandBarMode` (`.newTab`/`.editCurrent`), `CommandBarCommandID`;
  - `WindowState.requestCommandBar/archiveTab/reopenArchived/toggleBookmark/isBookmarked/clearHistory`;
  - `BrowserWindowController.showCommandBar/commandBar/confirmClearHistory`;
  - `CommandBarController.isKey/model/close`.
