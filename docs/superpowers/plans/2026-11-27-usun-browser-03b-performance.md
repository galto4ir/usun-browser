# Usun Browser — Plan 3B: Performance (Release build, benchmarks, ad and tracker blocking) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make Usun Browser measurably fast:
- a Release build;
- a benchmark script (launch, 20 tabs, memory) and a Speedometer 3 comparison sheet;
- built-in ad and tracker blocking, the biggest real-world speed-up: pages download less.

**Architecture:**
- **Blocking** happens in the engine bridge.
  - Every profile's `CefRequestContext` gets a `CefRequestContextHandler`. Its `GetResourceRequestHandler` runs on Chromium's IO thread and cancels a sub-resource request when its host (or a parent domain) is on the blocklist. Cancelling means setting `disable_default_handling` and returning no handler.
  - The decision lives in a small thread-safe C++ singleton, `UBBlocker`.
  - The blocklist is a host list (with request-type and third-party limits and host exceptions) generated from EasyList and EasyPrivacy by `scripts/update-blocklist.sh` and bundled with the app. The app never downloads it (spec §2: no automatic connections).
- **UsunCore** gets the blocking settings model, unit-tested:
  - on/off;
  - sites where blocking is off;
  - the site key of a URL.
- **The app:**
  - loads the list and settings at launch and hands them to the engine;
  - shows a shield with the number of blocked requests in the address pill;
  - adds menu items and command bar commands to turn blocking off for a site or everywhere.
- **Release:** `make build CONFIG=Release` (and `make release`). `scripts/smoke.sh` and `scripts/bench.sh` honour `CONFIG`.

**Tech Stack:** Swift 5 (app) / Swift 6 (UsunCore), Objective-C++ / C++20 (engine), CEF 158 (`CefRequestContextHandler`, `CefParseURL`), bash, XCTest.

**Spec:** `docs/superpowers/specs/2026-11-24-usun-browser-design.md` §2 (principles), §3.1 (engine bridge), §11 (out of scope: ad blocking is moved *into* v1 by this plan).
**Builds on:** Plans 1–3 (merged to `main`). Before starting, read:
- `App/Sources/Engine/UBProfileContext.mm`, `UBEngine.mm`, `UBTab.mm`;
- `App/Sources/SidebarView.swift` (`AddressPill`), `BrowserWindowController.swift` (command bar section), `AppDelegate.swift`;
- `scripts/smoke.sh` and `App/Sources/SmokeRunner.swift`.

---

## Decisions (read before starting)

- **Scope.** Release build, benchmarks, ad and tracker blocking.
  - **Preloading the command bar's top result is dropped.** CEF 158 has no preconnect or prerender API. The only workaround, a hidden browser per keystroke, costs more than it saves and would connect to sites the user didn't choose.
  - **Tab sleeping moves to Plan 6.** Closing a background tab's browser can cut off media playing in a cross-origin iframe or lose a half-filled form. A safe check needs a query to every frame, through the renderer, before sleeping. Chromium already throttles hidden tabs' timers, and Plan 2A's 12-hour archiving already frees idle Today tabs.
- **The blocklist (data, not code):**
  - **Sources:** `https://easylist.to/easylist/easylist.txt` and `https://easylist.to/easylist/easyprivacy.txt`.
  - **Kept:** host rules, `||host^` with no options or only options that name request types (script, image, stylesheet, xmlhttprequest, subdocument, ping, media, font, websocket, other, object) and `third-party`; and host exceptions, `@@||host…` without `$domain=` (path and other options ignored: allowing the whole host is the safe side; exceptions that only concern popups or element hiding are left out, as they never unblock a request). Host rules are what make pages lighter. Path and cosmetic rules would need a full filter engine; that is a possible later plan.
  - **Generated file:** `App/Resources/Blocklist/blocklist.txt`, one lowercase host per line, sorted and unique: `host` (every type), `host $opts` (only those types; with `third-party`, only when the top page's site is not the host or a subdomain of it) or `@@host` (never blocked). Rules for one host are merged: types are united, a rule with no type means all types, and third-party stays only if every rule has it. `extra-hosts.txt` entries have no limits. The script fails if soundcloud.com, otto.de or duckdns.org could be blocked beyond pings/WebSockets, if google.com, youtube.com, facebook.com or amazon.com are listed, or if doubleclick.net, google-analytics.com or googlesyndication.com are missing. Its header comment names the sources, the date, the licence and the format. It is committed and bundled.
  - **Loading:** `UBContentBlocking loadListAtPath:extraLines:` reads and parses the file in C++ on a background queue and swaps it into `UBBlocker`; requests that start meanwhile wait for it (at most 3 s), so the first page at launch is blocked too.
  - **Licence:** EasyList is dual-licensed GPLv3 / CC BY-SA 3.0. The bundled list is used under **CC BY-SA 3.0**. `App/Resources/Blocklist/LICENSE.txt` says so, and README credits it. The code stays MIT.
  - **Updates** come only by re-running `scripts/update-blocklist.sh` and committing the result. The app never fetches it.
- **What gets blocked:**
  - A request whose host, or any parent domain of it (not a bare TLD), is on the list, if its rule covers the request's type and page (see the line format above), unless the host or a parent domain is an exception. `ads.example.com` is blocked by `example.com` or `ads.example.com`.
  - Only for http and https. (The handler also checks ws and wss, but CEF 158 doesn't pass WebSocket handshakes to it, so WebSockets are never blocked; the smoke fixture proves it.)
  - **Never** a main-frame navigation (`RT_MAIN_FRAME`, or its `RT_NAVIGATION_PRELOAD_MAIN_FRAME` request): typing or clicking a listed site still opens it.
  - **Never** a download.
  - Sub-frames (ad iframes), scripts, images, XHR/fetch, pings, workers and service-worker requests are all blocked. The context handler sees every request of the profile, including requests with no browser.
- **Turning it off:**
  - **Everywhere:** app menu › "Block Ads and Trackers" (checked by default). Setting `contentBlocking.enabled` (`"true"`/`"false"`).
  - **For one site:** "Allow Ads on <site>" / "Block Ads on <site>" in the Bookmarks menu (renamed later if a Site menu appears) and in the command bar. Setting `contentBlocking.allowedSites`, a JSON array of site keys.
  - **The site key** is the top page's host, lowercased, without a leading `www.`. `https://www.example.com/a` → `example.com`. `file:` and other host-less pages have no site key and can't be allowed.
  - The engine decides with the **top page's** site. For the main frame's own requests that is `request_initiator`, the requesting document's origin (current even before the new page's commit reaches the UI thread); for other frames' requests, `browser->GetMainFrame()->GetURL()` (CEF allows that on any browser-process thread: `cef_browser.h`, `cef_frame.h`). For requests with no browser (service workers), the `request_initiator` origin is used. The site key is punycode, like GURL's host.
  - Changing either setting reloads the selected tab, so the change shows at once. A change applies to every tab's next request.
  - Both settings apply to every profile (like the search engine).
- **The shield:**
  - `UBTab.blockedCount` counts the requests the engine cancelled for that tab's browser since its address last changed (a `history.pushState` resets it too; accepted).
  - The engine posts each count to the main thread with the browser id and the site key it decided for. `UBEngine` finds the tab in its open-tab registry; the tab drops a count whose site key isn't its current address's. The tab tells its delegate at most once per run-loop turn.
  - The address pill shows `shield.lefthalf.filled` and the count when it's above 0. Its tooltip reads "N ads and trackers blocked on this page".
- **Smoke test hosts:**
  - In a smoke run only, `USUN_SMOKE_BLOCK_HOSTS` (`;`-separated list lines) adds rules to the list, because the bundled list can't contain test hosts.
  - The `blocking` scenario loads `tests/Fixtures/blocking.html`, all under `.test` (they never resolve): images from a listed host, its subdomain and an `$image` host (blocked); from an unlisted host, a `$ping` host and an `@@` subdomain of a listed host (not blocked); and a WebSocket to a listed host (not seen by the blocker). The run checks `blockedCount == 3`.
- **Release build:**
  - `CONFIG ?= Debug` in the Makefile; the app path follows it (`build/DerivedData/Build/Products/$(CONFIG)/…`).
  - `make release` = `make build CONFIG=Release`.
  - Both configurations already define `NDEBUG=1` for the engine (project.yml). Release adds Swift `-O` and whole-module optimisation (xcodegen's Release defaults).
- **Benchmarks:**
  - `scripts/bench.sh` runs the built app (honours `CONFIG`) with throwaway data folders and reports three numbers:
    1. **launch:** median over 5 runs of time to the first page loaded, from the `page` scenario's `elapsedMs`, plus the process wall time;
    2. **20 tabs:** time to open and load 20 local pages, from a new `bench` scenario;
    3. **memory:** total resident memory (RSS) of the app and its helpers once the 20 tabs are loaded. The app holds for `USUN_SMOKE_HOLD` seconds after writing its result, so the script can sample `ps`.
  - Speedometer 3 needs the network and a human, so it is a filled-in table in `docs/benchmarks.md`, with steps for Usun Browser (Release), Chrome, Arc and Safari.

## File map

```
Packages/UsunCore/Sources/UsunCore/
  ContentBlocking.swift          create: settings model (enabled, allowed sites, site key)
  Models.swift                   modify: SettingKey.contentBlockingEnabled/AllowedSites
  SmokeConfig.swift              modify: blocking and bench scenarios
Packages/UsunCore/Tests/UsunCoreTests/
  ContentBlockingTests.swift     create   SmokeConfigTests.swift  modify
App/Resources/Blocklist/
  blocklist.txt                  create (generated)   LICENSE.txt  create
App/Sources/Engine/
  UBBlocker.h / UBBlocker.mm     create: thread-safe host matching (C++)
  UBContentBlocking.h / .mm      create: Objective-C face for the app (configure, counts)
  UBProfileContext.mm            modify: request context handler
  UBTab.h / UBTab.mm / UBTab+Internal.h   modify: blockedCount, browserIdentifier
  UBEngine.mm / UBEngine+Internal.h       modify: count delivery by browser id
  UsunBrowser-Bridging-Header.h  modify: import UBContentBlocking.h
App/Sources/
  ContentBlockingSettings.swift  create: loads list + settings, applies to the engine
  TabViewModel.swift             modify: blockedCount published
  SidebarView.swift              modify: shield in AddressPill
  BrowserWindowController.swift  modify: allow/block-site action, commands
  MainMenu.swift / AppDelegate.swift      modify: menu items, launch
  SmokeRunner.swift              modify: blocking + bench scenarios, hold
tests/Fixtures/blocking.html     create
scripts/update-blocklist.sh      create   scripts/bench.sh  create
scripts/smoke.sh / Makefile / project.yml   modify
docs/benchmarks.md               create
README.md, CHANGELOG.md, spec §6/§11, plan series   modify
```

---

### Task 1: Release builds

**Files:** Modify: `Makefile`, `scripts/smoke.sh`, `README.md`

- [ ] **Step 1: Makefile.** Replace the first line and the `build` rule:

```make
CONFIG ?= Debug
APP := build/DerivedData/Build/Products/$(CONFIG)/Usun Browser.app
```

```make
build: project $(CEF_WRAPPER)
	xcodebuild -project UsunBrowser.xcodeproj -scheme UsunBrowser -configuration $(CONFIG) \
		-destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData -quiet build \
		$(SIGN_FLAGS)

# The optimized build (for daily use and benchmarks).
release:
	$(MAKE) build CONFIG=Release
```

Add `release` to `.PHONY`, and change `smoke: build` to run `CONFIG=$(CONFIG) scripts/smoke.sh`.

- [ ] **Step 2: smoke.sh.** Change the `APP=` line to `APP="$ROOT/build/DerivedData/Build/Products/${CONFIG:-Debug}/Usun Browser.app"`, and the "App not built" message to `run 'make build CONFIG=${CONFIG:-Debug}'`.

- [ ] **Step 3: Build and smoke both configurations**

Run: `make build && make smoke 2>&1 | tail -1`, then `make release && CONFIG=Release scripts/smoke.sh 2>&1 | tail -1`
Expected: `SMOKE PASS` twice. If the Release build fails in `bundle-cef.sh` or signing, read the script: it must use `$CONFIGURATION`/`$BUILT_PRODUCTS_DIR` from Xcode, not a hard-coded `Debug`. Fix that and say so in the commit message.

- [ ] **Step 4: README.** In Getting started, under the code block, add: "`make release` builds the optimized app (`build/DerivedData/Build/Products/Release/`): use it day to day and for benchmarks. `make smoke` and `scripts/bench.sh` accept `CONFIG=Release`."

- [ ] **Step 5: Commit** — `git commit -am "build: Release configuration (make release, CONFIG=Release for smoke)"`

---

### Task 2: The benchmark script

**Files:**
- Create: `scripts/bench.sh`, `docs/benchmarks.md`
- Modify: `Packages/UsunCore/Sources/UsunCore/SmokeConfig.swift`, `Packages/UsunCore/Tests/UsunCoreTests/SmokeConfigTests.swift`, `App/Sources/SmokeRunner.swift`

- [ ] **Step 1: Failing test.** Append to `SmokeConfigTests`:

```swift
    func testParsesBenchScenarioAndHold() throws {
        var env = full
        env["USUN_SMOKE_SCENARIO"] = "bench"
        env["USUN_SMOKE_HOLD"] = "7"
        let config = try XCTUnwrap(SmokeConfig(environment: env))
        XCTAssertEqual(config.scenario, .bench)
        XCTAssertEqual(config.hold, 7)
        env["USUN_SMOKE_HOLD"] = "nonsense"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).hold, 0)
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: full)).hold, 0)
    }
```

Run `cd Packages/UsunCore && swift test 2>&1 | tail -3`. Expected: build error (no `.bench`, no `hold`).

- [ ] **Step 2: SmokeConfig.**
  - Add `USUN_SMOKE_HOLD` (seconds to stay open after writing the result, default 0) and `bench` to the doc comment.
  - Add the case:

```swift
        /// Load `url`, then open tab-two.html in 19 more tabs, each selected so it loads;
        /// pass when all 20 have finished loading (`elapsedMs` is the time for all of them).
        case bench
```

  - Add the property `public let hold: TimeInterval`, set in `init?` with:

```swift
        self.hold = environment["USUN_SMOKE_HOLD"].flatMap(TimeInterval.init)
            .flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0
```

Run the tests again. Expected: `0 failures`.

- [ ] **Step 3: SmokeRunner.**
  - In `check()`, add `case .bench: checkBenchStep(selected)`.
  - In `finish(ok:)`, replace the final `DispatchQueue.main.async { NSApp.terminate(nil) }` with:

```swift
        // Benchmarks sample memory while the app is still open (USUN_SMOKE_HOLD).
        DispatchQueue.main.asyncAfter(deadline: .now() + config.hold) {
            NSApp.terminate(nil)
        }
```

  - Add:

```swift
    static let benchTabCount = 20

    /// bench: 20 tabs (the first page, then tab-two.html 19 times, each selected so it
    /// loads); pass when every tab has its title and none is loading.
    private func checkBenchStep(_ selected: TabViewModel) {
        let tabs = state.list.all.compactMap { state.model($0.id) }
        if dockStep == 0 {
            guard selected.tab?.title == config.expectedTitle else { return }
            for _ in 1..<Self.benchTabCount {
                state.newTab(url: secondPageURL)  // selects it, so it loads now
            }
            dockStep = 1
            return
        }
        guard tabs.count == Self.benchTabCount,
              tabs.allSatisfy({ $0.tab.map { !$0.isLoading && !$0.title.isEmpty } ?? false })
        else { return }
        finish(ok: true)
    }
```

  - Add `.bench` to the scenarios that may have more than one tab: it isn't in the `tabsOK` list, so nothing changes there.

- [ ] **Step 4: Create `scripts/bench.sh`** (`chmod +x`):

```bash
#!/bin/bash
# Benchmarks the built app with throwaway data folders (never your own):
#   launch   median time to the first page loaded, over 5 runs (plus process wall time)
#   20 tabs  time to open and load 20 local pages
#   memory   resident memory of the app and its helpers with those 20 tabs loaded
# CONFIG=Release scripts/bench.sh benchmarks the optimized build (make release first).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${CONFIG:-Debug}"
APP="$ROOT/build/DerivedData/Build/Products/$CONFIG/Usun Browser.app"
BIN="$APP/Contents/MacOS/Usun Browser"
[ -x "$BIN" ] || { echo "App not built: run 'make build CONFIG=$CONFIG'" >&2; exit 1; }
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PAGE="file://$ROOT/tests/Fixtures/smoke.html"

# run NAME SCENARIO HOLD -> writes $WORK/NAME.json, leaves the app running for HOLD s
launch() {
  local name="$1" scenario="$2" hold="$3"
  mkdir -p "$WORK/$name"
  USUN_DATA_ROOT="$WORK/$name" USUN_SMOKE_URL="$PAGE" USUN_SMOKE_TITLE="Usun Smoke OK" \
  USUN_SMOKE_SCENARIO="$scenario" USUN_SMOKE_OUT="$WORK/$name.json" USUN_SMOKE_TIMEOUT=60 \
  USUN_SMOKE_HOLD="$hold" "$BIN" >"$WORK/$name.log" 2>&1 &
  echo $!
}
wait_for() { for _ in $(seq 1 240); do [ -f "$1" ] && return 0; sleep 0.25; done; echo "timed out: $1" >&2; exit 1; }
ms() { sed -E 's/.*"elapsedMs":([0-9]+).*/\1/' "$1"; }

echo "Usun Browser benchmark ($CONFIG, $(sysctl -n machdep.cpu.brand_string))"

launches=(); walls=()
for i in 1 2 3 4 5; do
  start=$(perl -MTime::HiRes=time -e 'printf "%d", time*1000')
  pid=$(launch "launch$i" page 0)
  wait "$pid"
  end=$(perl -MTime::HiRes=time -e 'printf "%d", time*1000')
  grep -q '"ok":true' "$WORK/launch$i.json" || { echo "launch run $i failed" >&2; exit 1; }
  launches+=("$(ms "$WORK/launch$i.json")"); walls+=($((end - start)))
done
median() { printf '%s\n' "$@" | sort -n | sed -n 3p; }
echo "launch:  first page in $(median "${launches[@]}") ms (median of 5; process start to quit $(median "${walls[@]}") ms)"

pid=$(launch bench bench 8)
wait_for "$WORK/bench.json"
grep -q '"ok":true' "$WORK/bench.json" || { echo "bench run failed" >&2; cat "$WORK/bench.log" >&2; exit 1; }
sleep 2  # let the 20 renderers settle
rss_kb=$(ps -axo pid=,rss=,command= | awk -v pid="$pid" -v dir="$WORK/bench" \
  '$1 == pid || index($0, dir) { sum += $2 } END { print sum + 0 }')
wait "$pid" || true
echo "20 tabs: loaded in $(ms "$WORK/bench.json") ms"
echo "memory:  $((rss_kb / 1024)) MB resident (app + helpers, 20 tabs)"
```

- [ ] **Step 5: Run it**

Run: `make build && scripts/bench.sh`
Expected: three lines with plausible numbers (launch a few hundred ms; memory a few hundred MB to ~2 GB). If the memory line shows only the app process, the helpers' command lines don't contain the data folder. Check with `ps -axo command= | grep "Usun Browser Helper" | head -2`, and match on what they do contain (smoke.sh's `pkill -f "$HELPERS.*$WORK"` shows they include it).

- [ ] **Step 6: `docs/benchmarks.md`:**

````markdown
# Benchmarks

`scripts/bench.sh` measures Usun Browser on this Mac with throwaway data folders:

```bash
make release && CONFIG=Release scripts/bench.sh
```

| Date | Build | Launch (first page) | 20 tabs | Memory (20 tabs) | Notes |
|---|---|---|---|---|---|
| (fill in) | Release | | | | |

## Speedometer 3 (by hand)

Speedometer measures how fast web apps respond; higher is better. On the same Mac, on
power, with other apps closed, open https://browserbench.org/Speedometer3.1/ in each
browser and run it three times; record the median.

| Date | Usun Browser (Release) | Chrome | Arc | Safari |
|---|---|---|---|---|
| (fill in) | | | | |

Usun Browser, Chrome and Arc share Chromium, so their scores should be close; Safari uses
WebKit. Ad and tracker blocking doesn't change Speedometer (it has no ads) but makes real
sites load less.
````

- [ ] **Step 7: Commit**

```bash
git add scripts/bench.sh docs/benchmarks.md Packages/UsunCore App/Sources/SmokeRunner.swift
git commit -m "perf: benchmark script (launch, 20 tabs, memory) and Speedometer sheet"
```

---

### Task 3: The blocking settings model

**Files:**
- Create: `Packages/UsunCore/Sources/UsunCore/ContentBlocking.swift`, `Packages/UsunCore/Tests/UsunCoreTests/ContentBlockingTests.swift`
- Modify: `Packages/UsunCore/Sources/UsunCore/Models.swift`

- [ ] **Step 1: Failing tests.** Create `ContentBlockingTests.swift`:

```swift
import XCTest
@testable import UsunCore

final class ContentBlockingTests: XCTestCase {
    func testSiteKey() {
        XCTAssertEqual(ContentBlocking.siteKey(forURL: "https://www.Example.com/a?b"), "example.com")
        XCTAssertEqual(ContentBlocking.siteKey(forURL: "http://news.example.co.uk/"), "news.example.co.uk")
        XCTAssertEqual(ContentBlocking.siteKey(forURL: "https://localhost:3000/"), "localhost")
        XCTAssertNil(ContentBlocking.siteKey(forURL: "file:///tmp/a.html"))
        XCTAssertNil(ContentBlocking.siteKey(forURL: "about:blank"))
        XCTAssertNil(ContentBlocking.siteKey(forURL: ""))
    }

    func testDefaultsToOnWithNoAllowedSites() {
        let blocking = ContentBlocking(settings: { _ in nil })
        XCTAssertTrue(blocking.isEnabled)
        XCTAssertEqual(blocking.allowedSites, [])
    }

    func testReadsAndWritesSettings() {
        var stored: [String: String] = [:]
        var blocking = ContentBlocking(settings: { stored[$0] })
        blocking.isEnabled = false
        blocking.setAllowed(true, site: "example.com")
        blocking.setAllowed(true, site: "news.com")
        blocking.setAllowed(false, site: "news.com")
        for (key, value) in blocking.settings { stored[key] = value }

        XCTAssertEqual(stored[SettingKey.contentBlockingEnabled], "false")
        let reread = ContentBlocking(settings: { stored[$0] })
        XCTAssertFalse(reread.isEnabled)
        XCTAssertEqual(reread.allowedSites, ["example.com"])
        XCTAssertTrue(reread.isAllowed(site: "example.com"))
        XCTAssertFalse(reread.isAllowed(site: "news.com"))
    }

    func testUnreadableSettingsFallBackToDefaults() {
        let blocking = ContentBlocking(settings: { key in
            key == SettingKey.contentBlockingEnabled ? "maybe" : "not json"
        })
        XCTAssertTrue(blocking.isEnabled)
        XCTAssertEqual(blocking.allowedSites, [])
    }

    func testBlocklistParsing() {
        let text = "# EasyList hosts\n\nAds.Example.com\nexample.org\n  tracker.net  \n#comment\n"
        XCTAssertEqual(ContentBlocking.hosts(fromBlocklist: text), ["ads.example.com", "example.org", "tracker.net"])
    }
}
```

Run `cd Packages/UsunCore && swift test 2>&1 | tail -3`. Expected: build error (`cannot find 'ContentBlocking'`).

- [ ] **Step 2: Setting keys.** Add to `enum SettingKey` in `Models.swift`:

```swift
    /// Ad and tracker blocking on or off ("true"/"false"; on when missing).
    public static let contentBlockingEnabled = "contentBlocking.enabled"
    /// Sites where blocking is off: a JSON array of site keys (`ContentBlocking.siteKey`).
    public static let contentBlockingAllowedSites = "contentBlocking.allowedSites"
```

- [ ] **Step 3: Create `ContentBlocking.swift`:**

```swift
import Foundation

/// Ad and tracker blocking settings: on or off for the whole app, and the sites where it
/// is off. Read from and written to the settings table (`settings`), like DevToolsLayout.
public struct ContentBlocking: Equatable, Sendable {
    public var isEnabled: Bool
    public private(set) var allowedSites: [String]

    /// Reads the saved settings; anything missing or unreadable falls back to the
    /// default (blocking on, no allowed sites).
    public init(settings: (String) -> String?) {
        isEnabled = settings(SettingKey.contentBlockingEnabled) != "false"
        allowedSites = settings(SettingKey.contentBlockingAllowedSites)
            .flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
    }

    public func isAllowed(site: String) -> Bool {
        allowedSites.contains(site)
    }

    /// Turns blocking off (`allowed` true) or back on for `site`.
    public mutating func setAllowed(_ allowed: Bool, site: String) {
        allowedSites.removeAll { $0 == site }
        if allowed { allowedSites.append(site) }
        allowedSites.sort()
    }

    /// The settings to save.
    public var settings: [String: String] {
        let sites = (try? JSONEncoder().encode(allowedSites)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        return [
            SettingKey.contentBlockingEnabled: isEnabled ? "true" : "false",
            SettingKey.contentBlockingAllowedSites: sites,
        ]
    }

    /// The site a page belongs to, for "Allow Ads on <site>": its host, lowercased,
    /// without a leading "www.". Nil for pages without a host (file:, about:, data:).
    /// The engine (UBBlocker) derives the same key from the top page's URL.
    public static func siteKey(forURL url: String) -> String? {
        guard let host = URLComponents(string: url)?.host?.lowercased(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The hosts in a bundled blocklist file: one per line; blank lines and lines
    /// starting with "#" are skipped; lowercased and trimmed.
    public static func hosts(fromBlocklist text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }
}
```

- [ ] **Step 4: Run the tests.** Expected: `0 failures`.

- [ ] **Step 5: Commit** — `git add Packages/UsunCore && git commit -m "feat(core): ad and tracker blocking settings (on/off, allowed sites, site key)"`

---

### Task 4: The bundled blocklist

**Files:**
- Create: `scripts/update-blocklist.sh`, `App/Resources/Blocklist/blocklist.txt` (generated), `App/Resources/Blocklist/LICENSE.txt`
- Modify: `project.yml`

- [ ] **Step 1: Create `scripts/update-blocklist.sh`** (`chmod +x`):

```bash
#!/bin/bash
# Regenerates App/Resources/Blocklist/blocklist.txt: the plain host rules (||host^, with
# no options or only $third-party) of EasyList and EasyPrivacy, one host per line. Run it
# now and then and commit the result. The app never downloads anything: the list is
# bundled. The list is used under CC BY-SA 3.0 (see App/Resources/Blocklist/LICENSE.txt).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/App/Resources/Blocklist/blocklist.txt"
SOURCES=(https://easylist.to/easylist/easylist.txt https://easylist.to/easylist/easyprivacy.txt)
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

for url in "${SOURCES[@]}"; do
  curl -fsSL "$url" -o "$TMP/$(basename "$url")"
  head -1 "$TMP/$(basename "$url")" | grep -q '^\[Adblock Plus' || { echo "Not a filter list: $url" >&2; exit 1; }
done

HOSTS="$(cat "$TMP"/*.txt | tr -d '\r' \
  | grep -E '^\|\|[A-Za-z0-9.-]+\^(\$third-party)?$' \
  | sed -E 's/^\|\|([^^]+)\^.*$/\1/' | tr 'A-Z' 'a-z' \
  | grep -E '^[a-z0-9-]+(\.[a-z0-9-]+)+$' | sort -u)"
COUNT="$(printf '%s\n' "$HOSTS" | wc -l | tr -d ' ')"
[ "$COUNT" -gt 5000 ] || { echo "Only $COUNT hosts: refusing" >&2; exit 1; }

{
  echo "# Usun Browser blocklist: ad and tracker hosts from EasyList and EasyPrivacy"
  echo "# (https://easylist.to), plain host rules only. Generated $(date -u +%Y-%m-%d) by"
  echo "# scripts/update-blocklist.sh. Licensed CC BY-SA 3.0 (see LICENSE.txt). $COUNT hosts."
  printf '%s\n' "$HOSTS"
} > "$OUT"
echo "Wrote $COUNT hosts to $OUT"
```

- [ ] **Step 2: Run it.** `scripts/update-blocklist.sh`. Expected: `Wrote N hosts` with N in the tens of thousands. Sanity checks:
  - `grep -cx 'doubleclick.net' App/Resources/Blocklist/blocklist.txt` prints `1`.
  - `grep -cx 'google.com' App/Resources/Blocklist/blocklist.txt` prints `0`. If it prints 1, the extraction is too broad: stop and report.

- [ ] **Step 3: `App/Resources/Blocklist/LICENSE.txt`:**

```
blocklist.txt is derived from EasyList and EasyPrivacy (https://easylist.to), by The
EasyList authors (https://easylist.to/pages/about.html). It is used and redistributed
under the Creative Commons Attribution-ShareAlike 3.0 Unported licence
(https://creativecommons.org/licenses/by-sa/3.0/): it keeps only the plain host rules of
those lists, one host per line. Usun Browser's code is MIT-licensed; this file is not.
```

- [ ] **Step 4: Bundle it.** In `project.yml`, under the `UsunBrowser` target's `sources`, after the Fonts entry:

```yaml
      - path: App/Resources/Blocklist
        type: folder
        buildPhase: resources
```

Run `make build`, then `ls "build/DerivedData/Build/Products/Debug/Usun Browser.app/Contents/Resources/Blocklist/"`. Expected: `LICENSE.txt blocklist.txt`.

- [ ] **Step 5: Commit**

```bash
git add scripts/update-blocklist.sh App/Resources/Blocklist project.yml
git commit -m "feat: bundled ad and tracker host list from EasyList and EasyPrivacy (CC BY-SA 3.0)"
```

---

### Task 5: Blocking in the engine

**Files:**
- Create: `App/Sources/Engine/UBBlocker.h`, `App/Sources/Engine/UBBlocker.mm`, `App/Sources/Engine/UBContentBlocking.h`, `App/Sources/Engine/UBContentBlocking.mm`
- Modify: `App/Sources/Engine/UBProfileContext.mm`, `UBTab.h`, `UBTab.mm`, `UBTab+Internal.h`, `UBEngine.mm`, `UBEngine+Internal.h`, `UsunBrowser-Bridging-Header.h`

- [ ] **Step 1: `UBBlocker.h`** (C++ only, internal to the engine):

```cpp
#pragma once

#include <memory>
#include <mutex>
#include <string>
#include <unordered_set>

/// Decides which requests to cancel: those to a listed ad or tracker host (or a parent
/// domain of one), unless blocking is off or the top page's site is allowed. Lists are
/// set on the main thread and read on Chromium's IO thread, so every access is locked;
/// the host set itself is immutable once set (shared, never edited).
class UBBlocker {
 public:
  static UBBlocker& Shared();

  void SetHosts(std::unordered_set<std::string> hosts);
  void SetEnabled(bool enabled);
  void SetAllowedSites(std::unordered_set<std::string> sites);

  /// `request_host` lowercase; `site_url` is the top page's URL (or the initiator).
  bool ShouldBlock(const std::string& request_host, const std::string& site_url) const;

  /// The site key of a URL: its host, lowercased, without a leading "www." (empty if it
  /// has none). Must match ContentBlocking.siteKey(forURL:) in UsunCore.
  static std::string SiteKey(const std::string& url);

 private:
  UBBlocker() = default;
  mutable std::mutex mutex_;
  std::shared_ptr<const std::unordered_set<std::string>> hosts_ =
      std::make_shared<const std::unordered_set<std::string>>();
  std::unordered_set<std::string> allowed_sites_;
  bool enabled_ = true;
};
```

- [ ] **Step 2: `UBBlocker.mm`:**

```cpp
#include "UBBlocker.h"

#include <algorithm>
#include <cctype>

#include "include/cef_parser.h"

UBBlocker& UBBlocker::Shared() {
  static UBBlocker* blocker = new UBBlocker();  // never destroyed: used until exit
  return *blocker;
}

void UBBlocker::SetHosts(std::unordered_set<std::string> hosts) {
  auto shared = std::make_shared<const std::unordered_set<std::string>>(std::move(hosts));
  std::lock_guard<std::mutex> lock(mutex_);
  hosts_ = std::move(shared);
}

void UBBlocker::SetEnabled(bool enabled) {
  std::lock_guard<std::mutex> lock(mutex_);
  enabled_ = enabled;
}

void UBBlocker::SetAllowedSites(std::unordered_set<std::string> sites) {
  std::lock_guard<std::mutex> lock(mutex_);
  allowed_sites_ = std::move(sites);
}

std::string UBBlocker::SiteKey(const std::string& url) {
  CefURLParts parts;
  if (url.empty() || !CefParseURL(url, parts)) {
    return std::string();
  }
  std::string host = CefString(&parts.host).ToString();
  std::transform(host.begin(), host.end(), host.begin(), [](unsigned char c) { return std::tolower(c); });
  if (host.rfind("www.", 0) == 0) {
    host.erase(0, 4);
  }
  return host;
}

bool UBBlocker::ShouldBlock(const std::string& request_host, const std::string& site_url) const {
  std::shared_ptr<const std::unordered_set<std::string>> hosts;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!enabled_ || hosts_->empty()) {
      return false;
    }
    if (!allowed_sites_.empty() && allowed_sites_.contains(SiteKey(site_url))) {
      return false;
    }
    hosts = hosts_;
  }
  // "a.b.example.com", then "b.example.com", then "example.com" (never the bare TLD).
  std::string_view host(request_host);
  while (host.find('.') != std::string_view::npos) {
    if (hosts->contains(std::string(host))) {
      return true;
    }
    host.remove_prefix(host.find('.') + 1);
  }
  return false;
}
```

- [ ] **Step 3: `UBContentBlocking.h`** (what Swift sees):

```objc
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Ad and tracker blocking for every profile (the engine cancels matching requests).
/// Call from the main thread; takes effect for requests that start afterwards.
@interface UBContentBlocking : NSObject
/// The listed hosts (lowercase, one per element). Replaces the previous list.
+ (void)setBlockedHosts:(NSArray<NSString*>*)hosts;
@property(class, nonatomic) BOOL enabled;
/// Site keys (ContentBlocking.siteKey) where nothing is blocked.
+ (void)setAllowedSites:(NSArray<NSString*>*)sites;
@end

NS_ASSUME_NONNULL_END
```

`UBContentBlocking.mm` converts the arrays to `std::unordered_set<std::string>` (UTF8String) and calls `UBBlocker::Shared()`. Keep the `enabled` value in a static `BOOL` for the getter. Add `#import "UBContentBlocking.h"` to `UsunBrowser-Bridging-Header.h`.

- [ ] **Step 4: The request context handler.** In `UBProfileContext.mm`, add to the anonymous namespace:

```cpp
/// Cancels ad and tracker requests (UBBlocker) for every browser of the profile, and for
/// its service workers. Runs on the IO thread. Main-frame navigations and downloads are
/// never blocked.
class UBContentBlockingHandler : public CefRequestContextHandler {
 public:
  UBContentBlockingHandler() = default;
  UBContentBlockingHandler(const UBContentBlockingHandler&) = delete;
  UBContentBlockingHandler& operator=(const UBContentBlockingHandler&) = delete;

  CefRefPtr<CefResourceRequestHandler> GetResourceRequestHandler(
      CefRefPtr<CefBrowser> browser,
      CefRefPtr<CefFrame> frame,
      CefRefPtr<CefRequest> request,
      bool is_navigation,
      bool is_download,
      const CefString& request_initiator,
      bool& disable_default_handling) override {
    if (is_download || request->GetResourceType() == RT_MAIN_FRAME) {
      return nullptr;
    }
    CefURLParts parts;
    if (!CefParseURL(request->GetURL(), parts)) {
      return nullptr;
    }
    const std::string scheme = CefString(&parts.scheme).ToString();
    if (scheme != "http" && scheme != "https" && scheme != "ws" && scheme != "wss") {
      return nullptr;
    }
    std::string host = CefString(&parts.host).ToString();
    std::transform(host.begin(), host.end(), host.begin(), [](unsigned char c) { return std::tolower(c); });
    CefRefPtr<CefFrame> top = browser ? browser->GetMainFrame() : nullptr;
    const std::string site = top ? top->GetURL().ToString() : request_initiator.ToString();
    if (!UBBlocker::Shared().ShouldBlock(host, site)) {
      return nullptr;
    }
    disable_default_handling = true;  // no handler: the request is cancelled
    if (browser) {
      const int browser_id = browser->GetIdentifier();
      OnMain(^{ [UBEngine requestBlockedForBrowserID:browser_id]; });
    }
    return nullptr;
  }

 private:
  IMPLEMENT_REFCOUNTING(UBContentBlockingHandler);
};
```

Add the imports `#include "UBBlocker.h"`, `#include "include/cef_parser.h"`, `#include <algorithm>` and `#import "UBEngine+Internal.h"`. Change `CefRequestContext::CreateContext(settings, nullptr)` to `CefRequestContext::CreateContext(settings, new UBContentBlockingHandler())`.

- [ ] **Step 5: Counts reach the tab.**
  - In `UBEngine+Internal.h`, add:

```objc
/// The content blocker cancelled a request of the browser with this id (main thread).
+ (void)requestBlockedForBrowserID:(int)browserID;
```

  - In `UBEngine.mm`, implement it: find the tab in `g_open_tabs` whose `browserIdentifier == browserID` and call `[tab requestWasBlocked]`. An unknown id (DevTools, an already-closed tab) is ignored.
  - In `UBTab.h`, add `@property(nonatomic, readonly) NSInteger blockedCount;` with the doc comment "Requests the ad and tracker blocker cancelled on this page (since the last main-frame commit)".
  - In `UBTab+Internal.h`, add `- (int)browserIdentifier;` (0 before the browser exists) and `- (void)requestWasBlocked;`.
  - In `UBTab.mm`, add an `NSInteger _blockedCount` ivar and implement:
    - `browserIdentifier`: returns `_browser ? _browser->GetIdentifier() : 0`.
    - `requestWasBlocked`: increments the count and calls `[self stateChanged]`.
    - In `mainFrameURLChanged:`, reset it to 0 before `stateChanged`.

- [ ] **Step 6: Build.** `make build 2>&1 | grep error`. Expected: nothing. (The app doesn't load a list yet, so nothing is blocked; `make smoke` must still pass. Run it.)

- [ ] **Step 7: Commit** — `git add App/Sources/Engine && git commit -m "feat(engine): ad and tracker blocking for every profile, with per-tab counts"`

---

### Task 6: Blocking in the app: settings, menus, shield

**Files:**
- Create: `App/Sources/ContentBlockingSettings.swift`
- Modify: `AppDelegate.swift`, `MainMenu.swift`, `TabViewModel.swift`, `SidebarView.swift`, `BrowserWindowController.swift`, `CommandBarModel.swift`

- [ ] **Step 1: `ContentBlockingSettings.swift`:**

```swift
import Foundation
import UsunCore

/// Ad and tracker blocking for the whole app: loads the bundled list and the saved
/// settings at launch and keeps the engine (UBContentBlocking) in step with them.
final class ContentBlockingSettings {
    static let shared = ContentBlockingSettings()

    private(set) var model = ContentBlocking(settings: { _ in nil })
    private var store: BrowserStore?

    /// Reads the settings and the bundled list (plus, in a smoke run, the hosts in
    /// USUN_SMOKE_BLOCK_HOSTS) and hands them to the engine.
    func load(from store: BrowserStore) {
        self.store = store
        model = ContentBlocking(settings: { (try? store.setting($0)) ?? nil })
        var hosts: [String] = []
        if let url = Bundle.main.url(forResource: "blocklist", withExtension: "txt", subdirectory: "Blocklist"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            hosts = ContentBlocking.hosts(fromBlocklist: text)
        } else {
            NSLog("Usun: the bundled blocklist is missing; nothing will be blocked")
        }
        if SmokeRunner.isConfigured, let extra = ProcessInfo.processInfo.environment["USUN_SMOKE_BLOCK_HOSTS"] {
            hosts += extra.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        }
        UBContentBlocking.setBlockedHosts(hosts)
        apply()
    }

    var isEnabled: Bool { model.isEnabled }

    func setEnabled(_ enabled: Bool) {
        model.isEnabled = enabled
        save()
    }

    func isAllowed(site: String) -> Bool { model.isAllowed(site: site) }

    func setAllowed(_ allowed: Bool, site: String) {
        model.setAllowed(allowed, site: site)
        save()
    }

    private func save() {
        apply()
        guard let store else { return }
        do {
            for (key, value) in model.settings { try store.setSetting(key, to: value) }
        } catch {
            NSLog("Usun: could not save the blocking settings: %@", "\(error)")
        }
    }

    private func apply() {
        UBContentBlocking.enabled = model.isEnabled
        UBContentBlocking.setAllowedSites(model.allowedSites)
    }
}
```

In `AppDelegate.openFirstWindowIfReady`, call `ContentBlockingSettings.shared.load(from: opened.store)` right after `SearchSettings.shared.load(from: opened.store)`. It must come before any tab is created.

- [ ] **Step 2: Tabs publish their count.** In `TabViewModel`:
  - add `@Published private(set) var blockedCount = 0`;
  - in `tabDidChangeState(_:)`, add `if blockedCount != tab.blockedCount { blockedCount = tab.blockedCount }`.

- [ ] **Step 3: The shield.** Change `AddressPill` in `SidebarView.swift`:
  - It takes `blockedCount: Int`. The call site passes `selected?.blockedCount ?? 0`.
  - After the `Spacer`, when the count is above 0, add:

```swift
                if blockedCount > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "shield.lefthalf.filled")
                        Text("\(blockedCount)")
                    }
                    .font(Theme.ui(11, .medium))
                    .foregroundColor(Theme.muted)
                    .help("\(blockedCount) ads and trackers blocked on this page")
                }
```

(`SidebarView` already re-renders when the selected model changes; see `selectedSink` in WindowState.)

- [ ] **Step 4: Window actions.** In `BrowserWindowController`, add:

```swift
    /// The selected page's site key, if it has one (http/https pages).
    private var selectedSite: String? {
        state.selected.flatMap { ContentBlockingSettings.shared.model.isEnabled ? ContentBlocking.siteKey(forURL: $0.url) : nil }
    }

    /// "Allow Ads on <site>" / "Block Ads on <site>": then reloads the page so it shows.
    @objc func usunToggleSiteBlocking(_ sender: Any?) {
        guard let site = selectedSite else { return }
        let settings = ContentBlockingSettings.shared
        settings.setAllowed(!settings.isAllowed(site: site), site: site)
        state.selected?.tab?.reload()
    }
```

In `validateMenuItem`, before `default:`:

```swift
        case #selector(usunToggleSiteBlocking(_:)):
            guard let site = selectedSite else {
                item.title = "Allow Ads on This Site"
                return false
            }
            item.title = ContentBlockingSettings.shared.isAllowed(site: site) ? "Block Ads on \(site)" : "Allow Ads on \(site)"
            return true
```

In `AppDelegate`, add the app-wide toggle:

```swift
    /// App menu › Block Ads and Trackers: on or off everywhere; reloads the key window's
    /// page so the change shows.
    @objc func usunToggleContentBlocking(_ sender: Any?) {
        let settings = ContentBlockingSettings.shared
        settings.setEnabled(!settings.isEnabled)
        keyController?.state.selected?.tab?.reload()
    }
```

Its `validateMenuItem` case is `item.state = ContentBlockingSettings.shared.isEnabled ? .on : .off; return true`.

- [ ] **Step 5: Menus.** In `MainMenu.swift`:
  - In the app menu, after the Search Engine item, add `item("Block Ads and Trackers", #selector(AppDelegate.usunToggleContentBlocking(_:)), "")`.
  - In the Bookmarks menu, after a separator, add `item("Allow Ads on This Site", #selector(BrowserWindowController.usunToggleSiteBlocking(_:)), "")`.

- [ ] **Step 6: Command bar.**
  - Add `static let siteBlocking = "site-blocking"` to `CommandBarCommandID`, and the symbol `"shield.lefthalf.filled"` in `CommandBarModel.symbol(forCommand:)`.
  - In `availableCommands()`, when `selectedSite` is non-nil, append `CommandBarCommand(id: CommandBarCommandID.siteBlocking, title: <the menu item's current title>, keywords: ["ads", "trackers", "block", "allow"])`.
  - In `run(_:)`, map it to `usunToggleSiteBlocking(nil)`.

- [ ] **Step 7: Build, smoke, and try it** (`make build && make smoke`, both clean). By hand with `make run`:
  - A news site shows a shield with a count.
  - "Allow Ads on <site>" reloads the page with no shield.
  - Turning blocking off in the app menu removes shields everywhere after a reload.

- [ ] **Step 8: Commit** — `git add App/Sources && git commit -m "feat(app): ad and tracker blocking on by default, shield count, allow per site"`

---

### Task 7: End-to-end: the blocking smoke scenario

**Files:**
- Create: `tests/Fixtures/blocking.html`
- Modify: `SmokeConfig.swift`, `SmokeConfigTests.swift`, `SmokeRunner.swift`, `scripts/smoke.sh`

- [ ] **Step 1: Fixture** `tests/Fixtures/blocking.html`:

```html
<!doctype html>
<meta charset="utf-8">
<title>Usun Blocking Loading</title>
<!-- Two requests to blocked hosts (exact and subdomain), one to an allowed host. The .test
     hosts never resolve; the app counts only the requests it cancelled. -->
<img src="http://ads.usun-smoke.test/pixel.png">
<img src="http://deep.ads.usun-smoke.test/pixel.png">
<img src="http://cdn.usun-smoke.test/ok.png">
<script>
  let pending = document.images.length;
  for (const image of document.images) {
    image.onload = image.onerror = () => { if (--pending === 0) document.title = "Usun Blocking Done"; };
  }
</script>
```

- [ ] **Step 2: Test, then the scenario.** Add a SmokeConfig test that parses `blocking` as `.blocking`. Add the case:

```swift
        /// Load `url` (blocking.html) with USUN_SMOKE_BLOCK_HOSTS=ads.usun-smoke.test; pass
        /// when its title is `expectedTitle` and the tab counted exactly 2 blocked requests
        /// (the exact host and its subdomain, not cdn.usun-smoke.test).
        case blocking
```

- [ ] **Step 3: SmokeRunner.** Add `case .blocking:` to `check()`:

```swift
        case .blocking:
            guard title == config.expectedTitle, let tab = selected.tab else { return }
            let count = tab.blockedCount
            count == 2 ? finish(ok: true) : fail("expected 2 blocked requests, counted \(count)")
```

Add `.blocking` to the scenarios that must have exactly one tab (the `tabsOK` list).

- [ ] **Step 4: smoke.sh.** `run_app` passes the environment through, so set the extra host for this run only:

```bash
if want blocking; then
  USUN_SMOKE_BLOCK_HOSTS=ads.usun-smoke.test \
    run_app blocking blocking.html blocking "Usun Blocking Done" "$WORK/blocking" blocking.html
fi
```

(`run_app` launches the app with an explicit environment prefix. Check that variables exported before the call reach it; if they don't, add `USUN_SMOKE_BLOCK_HOSTS="${USUN_SMOKE_BLOCK_HOSTS:-}"` to the prefix in `run_app`.) Add the header line `#   blocking  requests to listed hosts (and their subdomains) are cancelled and counted; others are not` and `blocking` to the `SMOKE_ONLY` list.

- [ ] **Step 5: Run it, and prove it can fail.**
  - Run `make build && SMOKE_ONLY=blocking scripts/smoke.sh`. Expected: `PASS: blocking`.
  - Temporarily make `UBBlocker::ShouldBlock` check only the exact host (no parent walk). Run again: it must fail with "counted 1". Restore it.
  - Run the full `make smoke`. Expected: `SMOKE PASS`.

- [ ] **Step 6: Commit** — `git add -A tests/Fixtures Packages/UsunCore App/Sources/SmokeRunner.swift scripts/smoke.sh && git commit -m "test(smoke): listed hosts and their subdomains are blocked and counted"`

---

### Task 8: Spec, README, changelog, plan series, first benchmark numbers

**Files:** Modify: `docs/superpowers/specs/2026-11-24-usun-browser-design.md`, `README.md`, `CHANGELOG.md`, `docs/benchmarks.md`, `docs/superpowers/plans/2026-11-24-usun-browser-01-foundation.md`

- [ ] **Step 1: Spec.**
  - Remove "Ad or tracker blocking" from §11.
  - Add §6.8 "Ad and tracker blocking": on by default; EasyList/EasyPrivacy host rules, bundled; the app never downloads lists; never blocks main-frame navigations; a shield shows the count; can be turned off per site or everywhere; the lists are licensed CC BY-SA 3.0.
- [ ] **Step 2: README.**
  - In Features or Principles, add "Blocks ads and trackers by default, with no lists downloaded behind your back."
  - In "How it works", add a bullet on blocking and the CC BY-SA credit for EasyList.
- [ ] **Step 3: Benchmarks.** Run `make release && CONFIG=Release scripts/bench.sh` and `make build && scripts/bench.sh`. Put both rows (Release and Debug) in `docs/benchmarks.md`'s table with today's date.
- [ ] **Step 4: Plan series.** In the foundation plan's series table, add a row after 3: `| 3B | Performance (plan 2026-11-27-usun-browser-03b-performance.md, done) | Release build, scripts/bench.sh, ad and tracker blocking (EasyList host rules, shield, per-site allow). Dropped: command-bar preloading (no CEF preconnect/prerender API). Moved to 6: tab sleeping (needs a renderer check of every frame for playing media and edited forms before closing a background tab's browser) |`. Add "tab sleeping (see 3B)" to row 6.
- [ ] **Step 5: CHANGELOG.** Under Unreleased, add "### Plan 3B: performance" with New (Release build, bench script, blocking, shield, allow per site), Tests (blocking smoke, bench scenario) and the measured numbers.
- [ ] **Step 6: Full check.** `make test && make smoke`. Expected: `0 failures`, `SMOKE PASS` with ten runs.
- [ ] **Step 7: Commit** — `git commit -am "docs: ad and tracker blocking in the spec and README; Plan 3B done; first benchmarks"`

## Self-review notes

- **Coverage of the agreed direction:**
  - Release build: Task 1.
  - Benchmarks: Tasks 2 and 8.
  - Ad and tracker blocking: Tasks 3–7.
  - Preloading and tab sleeping: dropped and moved, with reasons (Decisions, Task 8 Step 4).
- **Principles (spec §2):** no automatic connections, because the list is bundled. No telemetry: counts stay in memory, per tab.
- **Thread safety:** `UBBlocker` locks every access, and its list is immutable and shared. Counts go to the main thread with `dispatch_async`. `browser->GetMainFrame()->GetURL()` is allowed on the IO thread (`cef_browser.h` line 57, `cef_frame.h` line 54).
- **Names used across tasks:**
  - Core: `ContentBlocking.siteKey(forURL:)` (`hosts(fromBlocklist:)` was removed after review: parsing lives in C++).
  - App: `ContentBlockingSettings.shared.{load,isEnabled,setEnabled,isAllowed,setAllowed,model}`.
  - Engine:
    - `UBContentBlocking.{loadListAtPath:extraLines:,enabled,setAllowedSites}`;
    - `UBTab.blockedCount`, `browserIdentifier`, `requestWasBlocked:`;
    - `+[UBEngine requestBlockedForBrowserID:siteKey:]`.
  - Smoke: `SmokeConfig.hold`, `.bench`, `.blocking`, `USUN_SMOKE_BLOCK_HOSTS`, `USUN_SMOKE_HOLD`.
