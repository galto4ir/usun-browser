# Usun Browser — Plan 1: Foundation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a macOS app, "Usun Browser.app", that opens a Usun-styled window with a sidebar (back, forward, reload, address field and the current tab) and one sandboxed Chromium tab you can browse with. Include a unit-tested Swift core and an automated end-to-end smoke test.

**Architecture:** Three layers.
- **Core:** a pure-Swift package, `Packages/UsunCore`, with no AppKit or CEF. It holds paths, address resolution and the smoke-test config.
- **Engine bridge:** Objective-C++ files in `App/Sources/Engine/`. This is the only code that touches CEF's C++ API. It exposes plain Objective-C classes to Swift: `UBEngine`, `UBProfileContext` and `UBTab`.
- **UI:** Swift and SwiftUI in `App/Sources/`.

CEF is the prebuilt 158.0.3 minimal distribution. It is downloaded and checked against its SHA-1 into `vendor/cef`, and its C++ wrapper library is built with CMake. XcodeGen generates the Xcode project from `project.yml`. A post-build script assembles the five CEF helper apps and the framework into the bundle and ad-hoc signs them.

**Tech Stack:**
- Swift 5 language mode on the Swift 6.4 toolchain, and Xcode 27.2
- SwiftUI and AppKit
- Objective-C++ (C++20)
- CEF 158.0.3 (Chromium 158.0.8127.18, macosarm64)
- CMake and XcodeGen
- XCTest
- macOS 14+ on arm64

**Spec:** `docs/superpowers/specs/2026-11-24-usun-browser-design.md`

---

## Plan series (this is plan 1 of 6)

| # | Plan | Delivers |
|---|---|---|
| **1** | **Foundation (this plan)** | CEF window, sidebar shell, one tab, sandbox, smoke test |
| 2 | Profiles and sidebar tabs (split: **2A Tabs** = plan 2026-11-25-usun-browser-02a-tabs.md, done; **2B Profiles** = plan 2026-11-25-usun-browser-02b-profiles.md, done) | SQLite store, multiple Profiles with isolated contexts, Pinned/Today/archived tabs, ⌘T/⌘W/⌘1–9, Profile switcher and swipe, Profile editor, session restore, isolation test. **Engine follow-ups from the Plan 1 engine review:** close tabs via `windowShouldClose` + `TryCloseBrowser` so onbeforeunload and unsaved-form prompts work (no force-close on ⌘W); open popups and ⌘-click as new tabs (`tab:wantsNewTabWithURL:disposition:`); renderer-crash panel (`OnRenderProcessTerminated`); validate menu items; address field resyncs on blur and Esc and hands focus to the page; cascade window autosave; profile ids use a `p-` prefix so they never collide with Chromium folders; Profiles/ listing must skip Chromium folders; `` and `NS_SWIFT_UI_ACTOR` on tab types; smoke test counts `OnBeforePopup` calls (popup.html must report 2) and covers the user-gesture same-tab load; smoke.sh derives its wait from SMOKE_TIMEOUT and kills helpers on a hang; **store traps found in the 2A core review:** never `INSERT OR REPLACE` into `profiles` (ON DELETE CASCADE deletes the profile's tabs; use UPDATE), migrations that rebuild `profiles` must turn foreign keys off before BEGIN and run `foreign_key_check` (otherwise DROP TABLE cascades), and deleting a profile must also delete its `selectedTab.<id>` setting |
| 2C | Arc-style sidebar (plan 2026-11-27-usun-browser-02c-arc-sidebar.md, done) | per-Profile themes with vibrancy, favorites grid, nested folders, cached site icons, profile menu, icon picker, theme editor; Arc import keeps folders, favorites, theme and icons |
| 3 | Command bar, history and bookmarks (plan 2026-11-27-usun-browser-03-command-bar.md, done) | History and bookmarks stores (FTS5), the ⌘T/⌘L command bar with ranking and commands, search engine setting. **Address resolution follow-ups from the Task 2–4 review:** check TLDs against a bundled IANA list (`node.js` becomes a search), IPv6 `[::1]:8080`, trailing dot, `intranet:8080`, spaces in paths, `/abs/path` to `file://`, `view-source:` inner scheme, `mailto:` and internal `usun://` pages, `SearchEngine` in its own file |
| 3B | Performance (plan 2026-11-27-usun-browser-03b-performance.md, done) | Release build, scripts/bench.sh, ad and tracker blocking (EasyList host rules, shield, per-site allow). Dropped: command-bar preloading (no CEF preconnect/prerender API). Moved to 6: tab sleeping (needs a renderer check of every frame for playing media and edited forms before closing a background tab's browser); redirects to listed hosts are not blocked yet (needs OnResourceRedirect and a local test server) |
| 4 | Split view | ⌘D/⌘⇧D, 2–4 panes, dividers, grouped sidebar item, pane focus. **Shortcut clash:** ⇧⌘D is DevTools' Toggle Dock since Plan 2B, but spec §6.5 wants it for Split Down; give Toggle Dock another key when building splits. Add Split Right / Split Down commands to the command bar (CommandBarCommandID) |
| 5 | Importer (split: **5A** = plan 2026-11-27-usun-browser-05a-import.md, done: Arc, Chrome, Brave and Edge; **5B** = next: Firefox, Chrome-family open tabs, first-launch import screen) | Arc, Chromium-family and Firefox readers, cookie decryption, import UI and summary. Imported bookmarks go through BookmarkStore.add; imported history needs a bulk HistoryStore insert that keeps visit counts and times |
| 6 | Polish | EN/МН localization, error and crash pages, stress test, README (About window done early, 2026-11-25); NetLog idle test proving no calls home; permission and download handlers; session-cookie persistence tied to a restore setting; Developer ID signing, hardened runtime, notarization (sign Libraries/*.dylib, real identity in bundle-cef.sh), CEF SHA-256 pin, CONFIG var for Release; spec gaps found in the 2A review: the styled load-error page with Retry (spec §9) and two-finger swipe on the page for Back/Forward (spec §6.6); restored titles kept when a restored tab fails to load; favicon retry after a failed download; a Settings window (the search engine moves there from the app menu; archive hours; language); internal usun:// pages (moved here from Plan 3, with the error pages); a bookmark manager (rename, delete, imported folders); tab sleeping (see 3B); blocking redirects to listed hosts (see 3B) |

Each plan ends with an app that works.

## Decisions made while writing this plan (checked against the CEF 158 headers)

- **Message loop:** `CefRunMessageLoop()` drives `[NSApp run]` (the `cefsimple` approach). The spec mentioned `external_message_pump`, but it isn't needed when CEF owns the loop, so this is simpler.
- **Sandbox is on from day one:**
  - Each helper calls `CefScopedSandboxContext::Initialize`, which loads `Libraries/libcef_sandbox.dylib` from the framework.
  - `CefSettings.no_sandbox = false`.
- **Closing tabs:** `DoClose()` returns `true` and removes the CEF view (on the next run-loop turn), so closing a tab never closes the window. CEF's default sends `performClose:` to the whole window.
- **Embedding style:** `SetAsChild()` sets `runtime_style = CEF_RUNTIME_STYLE_ALLOY` itself (`include/internal/cef_mac.h:111`).
- **Build flags:** CEF's wrapper is built with `-Werror`. The build script removes that one flag (and fails if it is still there), because Xcode 27's clang adds warnings CEF hasn't been tested with. The wrapper is configured against the current Xcode SDK (`CMAKE_OSX_SYSROOT`). The app includes CEF through `SYSTEM_HEADER_SEARCH_PATHS`, so CEF's own header warnings (`-Wcomma` in `cef_types_wrappers.h`) are not reported, and defines `CEF_USE_SANDBOX=1` like CEF's cmake does with `USE_SANDBOX=ON`.
- **Framework layout:** `bundle-cef.sh` copies the framework in the standard versioned layout (`Versions/A`, `Versions/Current -> A`, top-level symlinks), as CEF's `COPY_MAC_FRAMEWORK` macro does. With it, Xcode's embedded-framework validation passes and `codesign --verify --deep --strict` succeeds, so no validation override is needed.
- **Build-flag consistency:** the bridge compiles with `NDEBUG=1`, `-fno-rtti`, `-fno-exceptions` and C++20, matching how the Release wrapper library is built.
- **Window frame:** the Profile-color gradient tints the whole window frame, and the web view is inset 8 pt with rounded corners. This replaces the spec's "1 pt sidebar border", because the web view no longer touches the sidebar.
- **Engine review fixes:**
  - *Popups:* `UBTabClient::OnBeforePopup` always returns `true`. CEF's default gives a popup the opener's client, so the tab would start tracking the popup and quit would hang. A popup with a user gesture loads its URL in the same tab (plan 2 opens a new tab instead), but only for `http`/`https` URLs (checked with `CefParseURL`) or exactly `about:blank`.
  - *One browser per client:* the client records the id from the first `OnAfterCreated` and ignores every other browser in all callbacks.
  - *Closing:* `DoClose` takes the view from its `browser` argument and removes it on the next run-loop turn, so it works even if the tab is gone. A close requested before the browser exists is also deferred one turn. If `CreateBrowser` fails, the tab is marked closed and never registered, and the app shows "Usun Browser could not open a browser tab" and quits instead of showing a blank window.
  - *Quit:* a 3 s watchdog in `closeAllTabsAndQuit` logs the stuck tabs and ends the loop anyway, and `CefQuitMessageLoop` is called only once (the flag is also set when `CefRunMessageLoop` returns, so a late watchdog never fires during `CefShutdown`). A tab created during quit closes right away, and no first window opens once quit has started. Before `CefShutdown`, `shutdown` makes every tab still registered drop its `CefBrowser`/client (`releaseEngineObjects`), so nothing is released into a torn-down libcef at `exit()`.
  - *Profile failure:* `UBProfileContext` returns nil if `CreateContext` fails, and the app shows an alert and quits. It never falls back to the in-memory global context.
  - *Second launch:* `OnAlreadyRunningAppRelaunch` returns `true` and brings the running app forward. The new process gets `false` from `CefInitialize` with `CefGetExitCode() == CEF_RESULT_CODE_NORMAL_EXIT_PROCESS_NOTIFIED` and exits 0. Without this, CEF opens a Chrome-styled window.
  - *App shell:* `UBTabDelegate` gains optional `tabDidClose:`; if a tab dies on its own while its window is open and the app isn't quitting, the window closes. `UBApplication.terminate:` asks `applicationShouldTerminate:` first and treats `NSTerminateLater` as now. After the loop, main.swift posts `willTerminateNotification` and calls `tearDown()` (drops windows, tabs and the profile) before `CefShutdown`. The first window opens once both `applicationDidFinishLaunching` and `engineDidBecomeReady` have happened. The start page is `about:blank`. `SmokeRunner` and `windowWillClose` defer their work one run-loop turn. `isMovableByWindowBackground` is off so it can't steal drags from web content.
  - *Smoke:* `make smoke` also runs `tests/Fixtures/popup.html`. `smoke.sh` passes `--disable-popup-blocking`, because otherwise Chromium's popup blocker drops gesture-less popups before CEF sees them and the test would prove nothing. It also checks that the result URL is still the page. `SmokeRunner` fails if any window other than the tab's own is visible.
  - *Privacy:* one merged `--disable-features=MediaRouter,DialMediaRouteProvider,PrivacySandboxAdsAPIs,OptimizationHints,InterestFeedContentSuggestions`, appended to any existing value.

## File map

```
browser/
├── .gitignore                         # modify: add vendor/, build/, *.xcodeproj
├── LICENSE                            # create: MIT (copy of Terminal's, renamed)
├── TRADEMARKS.md                      # create: adapted from Terminal
├── README.md                          # create: getting started (expanded in plan 6)
├── Makefile                           # create: tools/cef/project/build/run/test/smoke
├── cef.lock                           # create: pinned CEF version, file and SHA-1
├── project.yml                        # create: XcodeGen spec
├── scripts/
│   ├── fetch-cef.sh                   # create: download and verify CEF into vendor/cef
│   ├── build-cef-wrapper.sh           # create: CMake-build libcef_dll_wrapper.a
│   ├── bundle-cef.sh                  # create: Xcode post-build, copy framework and make 5 helpers
│   └── smoke.sh                       # create: end-to-end smoke test
├── Packages/UsunCore/
│   ├── Package.swift
│   ├── Sources/UsunCore/
│   │   ├── AppPaths.swift             # where data lives
│   │   ├── AddressResolver.swift      # typed text → URL or search
│   │   └── SmokeConfig.swift          # USUN_SMOKE_* environment and result file
│   └── Tests/UsunCoreTests/
│       ├── AppPathsTests.swift
│       ├── AddressResolverTests.swift
│       └── SmokeConfigTests.swift
├── App/
│   ├── Info.plist
│   ├── Helper/
│   │   ├── Info.plist
│   │   └── main.mm                    # helper process entry (sandbox, then CefExecuteProcess)
│   └── Sources/
│       ├── main.swift                 # load CEF, NSApp, start engine, run loop
│       ├── AppDelegate.swift
│       ├── MainMenu.swift
│       ├── BrowserWindowController.swift
│       ├── TabViewModel.swift
│       ├── SidebarView.swift
│       ├── Theme.swift
│       ├── SmokeRunner.swift
│       └── Engine/
│           ├── UsunBrowser-Bridging-Header.h
│           ├── UBApplication.h / .mm  # NSApplication subclass with CefAppProtocol
│           ├── UBEngine.h / .mm       # CefInitialize, loop, quit, tab registry
│           ├── UBEngine+Internal.h
│           ├── UBProfileContext.h / .mm
│           ├── UBProfileContext+Internal.h
│           ├── UBTab.h / .mm
│           ├── UBTab+Internal.h
│           └── UBTabClient.h / .mm    # CefClient: life span, load and display handlers
└── tests/Fixtures/smoke.html, popup.html
```

---

### Task 1: Repository and tools

**Files:**
- Modify: `.gitignore`
- Create: `LICENSE`, `TRADEMARKS.md`, `tools.lock`, `scripts/fetch-tools.sh`

> **Why no Homebrew:** this Mac (M3 Pro) has the old Intel Homebrew under Rosetta, which can't install packages. The two build tools are official universal (arm64 + x86_64) release archives, checked against their SHA-256 and kept inside the project in `vendor/tools/` (ignored by git). Nothing is installed system-wide.

- [ ] **Step 1: Create `tools.lock`**

These digests come from the GitHub release pages (checked 2026-11-25).

```bash
# Build tools, downloaded into vendor/tools by scripts/fetch-tools.sh.
CMAKE_VERSION="4.5.1"
CMAKE_URL="https://github.com/Kitware/CMake/releases/download/v4.5.1/cmake-4.5.1-macos-universal.tar.gz"
CMAKE_SHA256="e1fb288543e4eb2a410e385ecebc64323bda51f0205782f2b094ccd5d572ca2d"
XCODEGEN_VERSION="2.48.0"
XCODEGEN_URL="https://github.com/yonaskolb/XcodeGen/releases/download/2.48.0/xcodegen.zip"
XCODEGEN_SHA256="620c9f0dc10849f94728ab5df52d225ebab8187439dd6fee1925e59e80dff892"
```

- [ ] **Step 2: Create `scripts/fetch-tools.sh`**

```bash
#!/bin/bash
# Downloads cmake and xcodegen (pinned in tools.lock) into vendor/tools.
# Result: vendor/tools/cmake/bin/cmake and vendor/tools/xcodegen/bin/xcodegen
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/tools.lock"
TOOLS="$ROOT/vendor/tools"
mkdir -p "$TOOLS"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

verify() {  # file expected-sha256
  local actual
  actual="$(shasum -a 256 "$1" | awk '{print $1}')"
  if [ "$actual" != "$2" ]; then
    echo "SHA-256 mismatch for $1: expected $2, got $actual" >&2
    exit 1
  fi
}

if [ "$(cat "$TOOLS/cmake/.version" 2>/dev/null)" != "$CMAKE_VERSION" ]; then
  echo "Downloading cmake $CMAKE_VERSION"
  curl -fL --progress-bar "$CMAKE_URL" -o "$WORK/cmake.tar.gz"
  verify "$WORK/cmake.tar.gz" "$CMAKE_SHA256"
  mkdir -p "$WORK/cmake"
  tar -xzf "$WORK/cmake.tar.gz" -C "$WORK/cmake"
  rm -rf "$TOOLS/cmake"
  # The archive holds cmake-<v>-macos-universal/CMake.app/Contents/{bin,share}.
  mv "$WORK"/cmake/*/CMake.app/Contents "$TOOLS/cmake"
  echo "$CMAKE_VERSION" > "$TOOLS/cmake/.version"
fi

if [ "$(cat "$TOOLS/xcodegen/.version" 2>/dev/null)" != "$XCODEGEN_VERSION" ]; then
  echo "Downloading xcodegen $XCODEGEN_VERSION"
  curl -fL --progress-bar "$XCODEGEN_URL" -o "$WORK/xcodegen.zip"
  verify "$WORK/xcodegen.zip" "$XCODEGEN_SHA256"
  unzip -q "$WORK/xcodegen.zip" -d "$WORK/xg"
  rm -rf "$TOOLS/xcodegen"
  # bin/xcodegen needs share/xcodegen next to it, so keep the whole folder.
  mv "$WORK/xg/xcodegen" "$TOOLS/xcodegen"
  echo "$XCODEGEN_VERSION" > "$TOOLS/xcodegen/.version"
fi

"$TOOLS/cmake/bin/cmake" --version | head -1
echo "xcodegen $("$TOOLS/xcodegen/bin/xcodegen" --version)"
```

Run: `chmod +x scripts/fetch-tools.sh && scripts/fetch-tools.sh`
Expected: the last two lines are `cmake version 4.5.1` and `xcodegen Version: 2.48.0` (or similar wording that includes 2.48.0). Running it again downloads nothing and prints the same two lines.

- [ ] **Step 2b: Initialize git**

Run: `cd /Users/galt/galt-tools/browser && git init -b main`
Expected: `Initialized empty Git repository`

- [ ] **Step 3: Replace `.gitignore`**

```gitignore
.DS_Store
icon-src/*.iconset
vendor/
build/
UsunBrowser.xcodeproj/
Packages/UsunCore/.build/
Packages/UsunCore/.swiftpm/
```

- [ ] **Step 4: Create `LICENSE`**

Copy Terminal's license, renaming it for the browser:

```bash
sed 's/Usun Terminal/Usun Browser/g' /Users/galt/galt-tools/terminal/LICENSE > LICENSE
tail -4 LICENSE
```
Expected: the last lines say `"Usun Browser" name, and the Usun Browser icon and logo artwork are NOT`.

- [ ] **Step 5: Create `TRADEMARKS.md`**

```markdown
# Name and logo

The source code of Usun Browser is open source under the [MIT License](LICENSE).
**The Usun brand is not.**

"Usun", "Usun Browser", and the Usun icons and logos are owned by
GaltOchir Davaa and are **not** covered by the MIT License. This includes:

- `icon-src/` (source artwork and icon master)
- `icons/` (generated app icons)

## What you can do

- Use, change and share the code, including in your own products, under the MIT License.
- Say your project is "based on Usun Browser" or "a fork of Usun Browser".
- Use the name and icon unchanged when writing about, reviewing or linking to the official project.

## What you can't do without permission

- Publish a fork, modified build or derived app under the name "Usun" or "Usun Browser", or a confusingly similar name.
- Use the Usun icons or logos in your own app or in a way that suggests it's an official Usun product.

## If you fork it

Before you distribute a build, please:

1. Pick your own app name and change `PRODUCT_NAME`, `PRODUCT_BUNDLE_IDENTIFIER` and the helper names in `project.yml` and `scripts/bundle-cef.sh`.
2. Replace the icons in `icons/` with your own.
3. Update the name and author details in `App/Info.plist`.

Questions or permission requests: [galto4ir.dev](https://galto4ir.dev)
```

- [ ] **Step 6: First commit**

```bash
git add .gitignore LICENSE TRADEMARKS.md tools.lock scripts/fetch-tools.sh docs icon-src icons
git commit -m "chore: start Usun Browser repo with spec, plan, icons, license and build tools"
```
Expected: the commit succeeds and `git status` is clean.

---

### Task 2: UsunCore package and `AppPaths`

**Files:**
- Create: `Packages/UsunCore/Package.swift`
- Create: `Packages/UsunCore/Sources/UsunCore/AppPaths.swift`
- Test: `Packages/UsunCore/Tests/UsunCoreTests/AppPathsTests.swift`

- [ ] **Step 1: Create `Package.swift`**

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "UsunCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "UsunCore", targets: ["UsunCore"]),
    ],
    targets: [
        .target(name: "UsunCore"),
        .testTarget(name: "UsunCoreTests", dependencies: ["UsunCore"]),
    ]
)
```

- [ ] **Step 2: Write the failing test** in `Tests/UsunCoreTests/AppPathsTests.swift`

```swift
import XCTest
@testable import UsunCore

final class AppPathsTests: XCTestCase {
    func testStandardRootIsInApplicationSupport() {
        let paths = AppPaths.standard(environment: [:])
        XCTAssertTrue(
            paths.root.path.hasSuffix("/Library/Application Support/Usun Browser"),
            paths.root.path
        )
    }

    func testDataRootCanBeOverriddenForTests() {
        let paths = AppPaths.standard(environment: ["USUN_DATA_ROOT": "/tmp/usun-test-root"])
        XCTAssertEqual(paths.root.path, "/tmp/usun-test-root")
    }

    func testEmptyOverrideIsIgnored() {
        let paths = AppPaths.standard(environment: ["USUN_DATA_ROOT": ""])
        XCTAssertTrue(paths.root.path.hasSuffix("/Usun Browser"))
    }

    func testChildPathsLiveInsideRoot() {
        let paths = AppPaths(root: URL(fileURLWithPath: "/r", isDirectory: true))
        XCTAssertEqual(paths.profilesDirectory.path, "/r/Profiles")
        XCTAssertEqual(paths.profileDirectory(id: "personal").path, "/r/Profiles/personal")
        XCTAssertEqual(paths.database.path, "/r/app.sqlite")
        XCTAssertEqual(paths.cefLog.path, "/r/cef.log")
    }

    func testCEFRootIsTheProfilesFolder() {
        let paths = AppPaths(root: URL(fileURLWithPath: "/r", isDirectory: true))
        XCTAssertEqual(paths.cefRootCachePath.path, "/r/Profiles")
        // CEF only persists a profile whose folder is a direct child of its root.
        XCTAssertEqual(
            paths.profileDirectory(id: "personal").deletingLastPathComponent().path,
            paths.cefRootCachePath.path
        )
    }

    func testProfileIDValidation() {
        for ok in ["personal", "work", "A1_b-2", "profiles", "profile_x", "defaults", UUID().uuidString, String(repeating: "a", count: 64)] {
            XCTAssertTrue(AppPaths.isValidProfileID(ok), ok)
        }
        for bad in ["", "../x", "a/b", ".", "a b", "münchen", String(repeating: "a", count: 65)] {
            XCTAssertFalse(AppPaths.isValidProfileID(bad), bad)
        }
    }

    func testChromiumFolderNamesAreReserved() {
        let reserved = [
            "default", "Default", "DEFAULT", "guest", "System",
            "Profile1", "profile-2", "PROFILE-10",
            "Dictionaries", "Variations", "BrowserMetrics", "Crashpad",
            "ShaderCache", "GrShaderCache", "GraphiteDawnCache", "SODA",
            "component_crx_cache", "extensions_crx_cache", "segmentation_platform",
            "optimization_guide_model_store", "hyphen-data", "OnDeviceHeadSuggestModel",
            "CertificateRevocation", "ChromeFeatureState", "GPUPersistentCache",
            "NativeMessagingHosts", "OptGuidePredictionModels", "OptimizationGuideModelsManifest",
            // Contain spaces, so already rejected by the character rule.
            "System Profile", "Guest Profile", "Profile 1", "Safe Browsing",
        ]
        for id in reserved {
            XCTAssertFalse(AppPaths.isValidProfileID(id), id)
        }
    }
}
```

- [ ] **Step 3: Run it to verify it fails**

Run: `cd Packages/UsunCore && swift test --filter AppPathsTests`
Expected: a compile error, `cannot find 'AppPaths' in scope`.

- [ ] **Step 4: Implement `Sources/UsunCore/AppPaths.swift`**

```swift
import Foundation

/// Where Usun Browser keeps its data on disk.
/// App data (database, CEF log) lives in `root`; each profile is a folder in `Profiles/`,
/// which is also CEF's `root_cache_path` (see `cefRootCachePath`).
public struct AppPaths: Sendable, Equatable {
    public static let appFolderName = "Usun Browser"
    /// Environment variable that moves all data elsewhere (used by tests and the smoke test).
    public static let dataRootVariable = "USUN_DATA_ROOT"

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public static func standard(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> AppPaths {
        if let override = environment[dataRootVariable], !override.isEmpty {
            return AppPaths(root: URL(fileURLWithPath: override, isDirectory: true))
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return AppPaths(root: support.appendingPathComponent(appFolderName, isDirectory: true))
    }

    public var profilesDirectory: URL {
        root.appendingPathComponent("Profiles", isDirectory: true)
    }

    /// CEF's `root_cache_path`. CEF only stores a profile on disk when the profile's folder
    /// is a direct child of this path (otherwise the profile silently stays in memory),
    /// so profiles live in `Profiles/` and the root is `Profiles/` itself.
    public var cefRootCachePath: URL { profilesDirectory }

    /// Folder names Chromium itself uses inside `cefRootCachePath` (lowercased; APFS
    /// compares names case-insensitively). Names with spaces ("System Profile",
    /// "Safe Browsing", ...) can't collide because ids never contain spaces.
    static let reservedProfileIDs: Set<String> = [
        "default", "guest", "system",
        "dictionaries", "variations", "browsermetrics", "crashpad",
        "shadercache", "grshadercache", "graphitedawncache", "soda",
        "component_crx_cache", "extensions_crx_cache", "segmentation_platform",
        "optimization_guide_model_store", "hyphen-data", "ondeviceheadsuggestmodel",
        "certificaterevocation", "chromefeaturestate", "gpupersistentcache",
        "nativemessaginghosts", "optguidepredictionmodels", "optimizationguidemodelsmanifest",
    ]

    /// Profile ids become directory names, so only a safe subset is allowed:
    /// 1–64 characters from `[A-Za-z0-9_-]`, not one of Chromium's own folder names,
    /// and not shaped like Chromium's multi-profile folders ("Profile 1", "Profile-2", ...).
    public static func isValidProfileID(_ id: String) -> Bool {
        guard !id.isEmpty, id.utf8.count <= 64, id.utf8.allSatisfy({ b in
            (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x2D || b == 0x5F
        }) else { return false }
        let lower = id.lowercased()
        if reservedProfileIDs.contains(lower) { return false }
        if lower.hasPrefix("profile") {
            var rest = lower.dropFirst("profile".count)
            if rest.first == "-" { rest = rest.dropFirst() }
            if !rest.isEmpty && rest.allSatisfy({ $0.isASCII && $0.isNumber }) { return false }
        }
        return true
    }

    public func profileDirectory(id: String) -> URL {
        precondition(AppPaths.isValidProfileID(id), "invalid profile id: \(id)")
        return profilesDirectory.appendingPathComponent(id, isDirectory: true)
    }

    public var database: URL {
        root.appendingPathComponent("app.sqlite")
    }

    public var cefLog: URL {
        root.appendingPathComponent("cef.log")
    }
}
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `swift test --filter AppPathsTests`
Expected: `Executed 7 tests, with 0 failures`

- [ ] **Step 6: Commit**

```bash
cd /Users/galt/galt-tools/browser
git add Packages/UsunCore
git commit -m "feat(core): add UsunCore package with AppPaths"
```

---

### Task 3: `AddressResolver`

**Files:**
- Create: `Packages/UsunCore/Sources/UsunCore/AddressResolver.swift`
- Test: `Packages/UsunCore/Tests/UsunCoreTests/AddressResolverTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import XCTest
@testable import UsunCore

final class AddressResolverTests: XCTestCase {
    private let resolver = AddressResolver(searchEngine: .google)

    private func searchQuery(_ url: URL?) -> String? {
        guard let url, let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        return items.first { $0.name == "q" }?.value
    }

    func testFullURLIsKept() {
        XCTAssertEqual(resolver.resolve("https://example.com/a?b=1")?.absoluteString, "https://example.com/a?b=1")
    }

    func testBareDomainGetsHTTPS() {
        XCTAssertEqual(resolver.resolve("example.com")?.absoluteString, "https://example.com")
    }

    func testDomainWithPathAndQuery() {
        XCTAssertEqual(resolver.resolve("sub.example.co.uk/path?q=1")?.absoluteString,
                       "https://sub.example.co.uk/path?q=1")
    }

    func testLocalhostGetsHTTP() {
        XCTAssertEqual(resolver.resolve("localhost:3000")?.absoluteString, "http://localhost:3000")
    }

    func testIPv4GetsHTTP() {
        XCTAssertEqual(resolver.resolve("192.168.1.10/admin")?.absoluteString, "http://192.168.1.10/admin")
    }

    func testWhitespaceIsTrimmed() {
        XCTAssertEqual(resolver.resolve("  example.com \n")?.absoluteString, "https://example.com")
    }

    func testWordsBecomeSearch() {
        let url = resolver.resolve("hello world")
        XCTAssertEqual(url?.host, "www.google.com")
        XCTAssertEqual(url?.path, "/search")
        XCTAssertEqual(searchQuery(url), "hello world")
    }

    func testSingleWordBecomesSearch() {
        XCTAssertEqual(searchQuery(resolver.resolve("swift")), "swift")
    }

    func testNumberWithDotIsSearchNotHost() {
        XCTAssertEqual(searchQuery(resolver.resolve("1.5")), "1.5")
    }

    func testEmptyInputIsNil() {
        XCTAssertNil(resolver.resolve("   "))
    }

    func testAboutAndFileSchemes() {
        XCTAssertEqual(resolver.resolve("about:blank")?.absoluteString, "about:blank")
        XCTAssertEqual(resolver.resolve("file:///tmp/a.html")?.absoluteString, "file:///tmp/a.html")
    }

    func testOtherSearchEngines() {
        let ddg = AddressResolver(searchEngine: .duckDuckGo).resolve("cats")
        XCTAssertEqual(ddg?.host, "duckduckgo.com")
        XCTAssertEqual(searchQuery(ddg), "cats")
        let brave = AddressResolver(searchEngine: .brave).resolve("cats")
        XCTAssertEqual(brave?.host, "search.brave.com")
        XCTAssertEqual(searchQuery(brave), "cats")
    }

    func testPlusIsEncodedInSearch() {
        let url = resolver.resolve("c++ tutorial")
        XCTAssertEqual(url?.absoluteString, "https://www.google.com/search?q=c%2B%2B%20tutorial")
        XCTAssertEqual(searchQuery(url), "c++ tutorial")
    }

    func testUnicodeHostBecomesPunycode() {
        XCTAssertEqual(resolver.resolve("münchen.de")?.host, "xn--mnchen-3ya.de")
    }

    func testHostlessHTTPGoesToSearch() {
        for input in ["http:", "http://", "https:/x"] {
            let url = resolver.resolve(input)
            XCTAssertEqual(url?.host, "www.google.com", input)
            XCTAssertEqual(searchQuery(url), input, input)
        }
        XCTAssertEqual(resolver.resolve("HTTPS://Example.com/a")?.absoluteString, "HTTPS://Example.com/a")
    }

    func testJavaScriptSchemeIsNeverReturned() {
        for input in ["javascript:alert(1)", "JavaScript:alert(1)"] {
            let url = resolver.resolve(input)
            XCTAssertEqual(url?.host, "www.google.com", input)
            XCTAssertEqual(url?.scheme, "https", input)
        }
    }
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd Packages/UsunCore && swift test --filter AddressResolverTests`
Expected: a compile error, `cannot find 'AddressResolver' in scope`.

- [ ] **Step 3: Implement `AddressResolver.swift`**

```swift
import Foundation

public enum SearchEngine: String, Sendable, CaseIterable {
    case google
    case duckDuckGo
    case brave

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

/// Turns what the user typed in the address field into a URL to load.
/// Rules: known scheme → as is; localhost/IPv4 → http://; something.tld → https://; anything else → web search.
public struct AddressResolver: Sendable {
    public var searchEngine: SearchEngine

    private static let schemes: Set<String> = ["http", "https", "file", "about", "data", "view-source"]

    public init(searchEngine: SearchEngine = .google) {
        self.searchEngine = searchEngine
    }

    public func resolve(_ raw: String) -> URL? {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }

        if let colon = input.firstIndex(of: ":"),
           Self.schemes.contains(input[..<colon].lowercased()),
           let url = URL(string: input) {
            let scheme = input[..<colon].lowercased()
            let needsHost = scheme == "http" || scheme == "https"
            if !needsHost || !(url.host ?? "").isEmpty { return url }
        }

        if !input.contains(where: \.isWhitespace) {
            let host = Self.host(of: input)
            if Self.isLocal(host), let url = URL(string: "http://" + input) { return url }
            if Self.isDomain(host), let url = URL(string: "https://" + input) { return url }
        }

        return searchEngine.searchURL(for: input)
    }

    /// "example.com:8080/path?x" → "example.com"
    private static func host(of input: String) -> String {
        let end = input.firstIndex(where: { "/?#".contains($0) }) ?? input.endIndex
        let hostAndPort = input[..<end]
        let host = hostAndPort.split(separator: ":", maxSplits: 1).first.map(String.init) ?? ""
        return host.lowercased()
    }

    private static func isLocal(_ host: String) -> Bool {
        host == "localhost" || isIPv4(host)
    }

    private static func isIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { part in
            guard let n = Int(part), part.allSatisfy(\.isNumber) else { return false }
            return (0...255).contains(n)
        }
    }

    private static func isDomain(_ host: String) -> Bool {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let tld = labels.last, tld.count >= 2, tld.allSatisfy(\.isLetter) else {
            return false
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        return labels.allSatisfy { label in
            !label.isEmpty && label.unicodeScalars.allSatisfy { allowed.contains($0) }
        }
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter AddressResolverTests`
Expected: `Executed 12 tests, with 0 failures`

- [ ] **Step 5: Commit**

```bash
cd /Users/galt/galt-tools/browser
git add Packages/UsunCore
git commit -m "feat(core): resolve typed addresses to URLs or web search"
```

---

### Task 4: `SmokeConfig`

The smoke test launches the real app, which loads a local page and writes a result file. This type reads the `USUN_SMOKE_*` environment variables and writes the JSON result.

**Files:**
- Create: `Packages/UsunCore/Sources/UsunCore/SmokeConfig.swift`
- Test: `Packages/UsunCore/Tests/UsunCoreTests/SmokeConfigTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import XCTest
@testable import UsunCore

final class SmokeConfigTests: XCTestCase {
    private let full = [
        "USUN_SMOKE_URL": "file:///tmp/smoke.html",
        "USUN_SMOKE_TITLE": "Usun Smoke OK",
        "USUN_SMOKE_OUT": "/tmp/out.json",
    ]

    func testNilWhenNotConfigured() {
        XCTAssertNil(SmokeConfig(environment: [:]))
        XCTAssertNil(SmokeConfig(environment: ["USUN_SMOKE_URL": "file:///tmp/x.html"]))
    }

    func testParsesEnvironment() throws {
        let config = try XCTUnwrap(SmokeConfig(environment: full))
        XCTAssertEqual(config.url.absoluteString, "file:///tmp/smoke.html")
        XCTAssertEqual(config.expectedTitle, "Usun Smoke OK")
        XCTAssertEqual(config.output.path, "/tmp/out.json")
        XCTAssertEqual(config.timeout, 30)
    }

    func testCustomTimeout() throws {
        var env = full
        env["USUN_SMOKE_TIMEOUT"] = "5"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).timeout, 5)
    }

    func testInvalidTimeoutsFallBackToDefault() throws {
        for bad in ["abc", "-5", "0", "inf", "nan"] {
            var env = full
            env["USUN_SMOKE_TIMEOUT"] = bad
            XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).timeout, 30, bad)
        }
    }

    func testWritesSortedJSON() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        var env = full
        env["USUN_SMOKE_OUT"] = dir.appendingPathComponent("r.json").path
        let config = try XCTUnwrap(SmokeConfig(environment: env))

        try config.write(.init(ok: true, title: "Usun Smoke OK", url: "file:///tmp/smoke.html", elapsedMs: 42))

        let text = try String(contentsOf: config.output, encoding: .utf8)
        XCTAssertEqual(text, #"{"elapsedMs":42,"ok":true,"title":"Usun Smoke OK","url":"file:\/\/\/tmp\/smoke.html"}"#)
    }
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd Packages/UsunCore && swift test --filter SmokeConfigTests`
Expected: a compile error, `cannot find 'SmokeConfig' in scope`.

- [ ] **Step 3: Implement `SmokeConfig.swift`**

```swift
import Foundation

/// End-to-end smoke test settings, read from the environment:
/// USUN_SMOKE_URL (page to load), USUN_SMOKE_TITLE (title that means success),
/// USUN_SMOKE_OUT (result JSON path), USUN_SMOKE_TIMEOUT (seconds, default 30).
public struct SmokeConfig: Sendable, Equatable {
    public struct Result: Codable, Equatable, Sendable {
        public let ok: Bool
        public let title: String
        public let url: String
        public let elapsedMs: Int

        public init(ok: Bool, title: String, url: String, elapsedMs: Int) {
            self.ok = ok
            self.title = title
            self.url = url
            self.elapsedMs = elapsedMs
        }
    }

    public let url: URL
    public let expectedTitle: String
    public let output: URL
    public let timeout: TimeInterval

    public init?(environment: [String: String]) {
        guard let rawURL = environment["USUN_SMOKE_URL"], let url = URL(string: rawURL),
              let title = environment["USUN_SMOKE_TITLE"], !title.isEmpty,
              let out = environment["USUN_SMOKE_OUT"], !out.isEmpty
        else { return nil }
        self.url = url
        self.expectedTitle = title
        self.output = URL(fileURLWithPath: out)
        self.timeout = environment["USUN_SMOKE_TIMEOUT"].flatMap(TimeInterval.init)
            .flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 30
    }

    public func write(_ result: Result) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(result).write(to: output, options: .atomic)
    }
}
```

- [ ] **Step 4: Run the full core test suite**

Run: `swift test`
Expected: `Executed 28 tests, with 0 failures`

- [ ] **Step 5: Commit**

```bash
cd /Users/galt/galt-tools/browser
git add Packages/UsunCore
git commit -m "feat(core): add smoke test config and result writer"
```

---

### Task 5: Fetch CEF and build the wrapper library

**Files:**
- Create: `cef.lock`, `scripts/fetch-cef.sh`, `scripts/build-cef-wrapper.sh`

- [ ] **Step 1: Create `cef.lock`**

These values come from `https://cef-builds.spotifycdn.com/index.json` (macosarm64, latest stable, as of 2026-11-24).

```bash
# Pinned CEF build. To update: pick a new "stable" macosarm64 "minimal" entry from
# https://cef-builds.spotifycdn.com/index.json, change these three lines, run `make cef`.
CEF_VERSION="158.0.3+g8c29be2+chromium-158.0.8127.18"
CEF_FILE="cef_binary_158.0.3+g8c29be2+chromium-158.0.8127.18_macosarm64_minimal.tar.bz2"
CEF_SHA1="25c8a98f652214b852f06ec943b504415d115e74"
```

- [ ] **Step 2: Create `scripts/fetch-cef.sh`**

```bash
#!/bin/bash
# Downloads the CEF build pinned in cef.lock into vendor/cef and verifies its SHA-1.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/cef.lock"
DEST="$ROOT/vendor/cef"
STAMP="$DEST/.cef-version"

if [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$CEF_VERSION" ]; then
  echo "CEF $CEF_VERSION already in vendor/cef"
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
ENCODED="${CEF_FILE//+/%2B}"

echo "Downloading $CEF_FILE"
curl -fL --progress-bar "https://cef-builds.spotifycdn.com/$ENCODED" -o "$WORK/cef.tar.bz2"

ACTUAL="$(shasum -a 1 "$WORK/cef.tar.bz2" | awk '{print $1}')"
if [ "$ACTUAL" != "$CEF_SHA1" ]; then
  echo "SHA-1 mismatch: expected $CEF_SHA1, got $ACTUAL" >&2
  exit 1
fi

mkdir -p "$WORK/x" "$ROOT/vendor"
tar -xjf "$WORK/cef.tar.bz2" -C "$WORK/x"
rm -rf "$DEST"
mv "$WORK/x/${CEF_FILE%.tar.bz2}" "$DEST"
echo "$CEF_VERSION" > "$STAMP"
echo "CEF $CEF_VERSION ready in vendor/cef"
```

- [ ] **Step 3: Create `scripts/build-cef-wrapper.sh`**

```bash
#!/bin/bash
# Builds libcef_dll_wrapper.a (CEF's C++ wrapper) for arm64 Release.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CEF="$ROOT/vendor/cef"
[ -d "$CEF" ] || { echo "vendor/cef missing: run scripts/fetch-cef.sh first" >&2; exit 1; }

# CEF compiles with -Werror; newer Xcode clang versions add warnings CEF has not
# been tested with. Drop only that flag (vendor/cef is re-extracted on update).
sed -i '' '/^[[:space:]]*-Werror[[:space:]]/d' "$CEF/cmake/cef_variables.cmake"
if grep -q -- '-Werror' "$CEF/cmake/cef_variables.cmake"; then
  echo "error: could not remove -Werror" >&2
  exit 1
fi

CMAKE="$ROOT/vendor/tools/cmake/bin/cmake"
[ -x "$CMAKE" ] || { echo "cmake missing: run scripts/fetch-tools.sh first" >&2; exit 1; }

"$CMAKE" -S "$CEF" -B "$CEF/build" -DPROJECT_ARCH=arm64 -DCMAKE_BUILD_TYPE=Release -DUSE_SANDBOX=ON \
  -DCMAKE_OSX_SYSROOT="$(xcrun --sdk macosx --show-sdk-path)"
"$CMAKE" --build "$CEF/build" --target libcef_dll_wrapper -j "$(sysctl -n hw.ncpu)"
ls -la "$CEF/build/libcef_dll_wrapper/libcef_dll_wrapper.a"
```

- [ ] **Step 4: Run both scripts**

Run: `chmod +x scripts/*.sh && scripts/fetch-cef.sh && scripts/build-cef-wrapper.sh`
Expected:
- `CEF 158.0.3+g8c29be2+chromium-158.0.8127.18 ready in vendor/cef`
- a CMake summary that includes `CEF sandbox: ON`
- a final `ls` line showing `libcef_dll_wrapper.a`

Then check: `ls "vendor/cef/Release/Chromium Embedded Framework.framework/Libraries/libcef_sandbox.dylib"` should print that path.

- [ ] **Step 5: Run the fetch again to check it skips the download**

Run: `scripts/fetch-cef.sh`
Expected: `CEF 158.0.3+g8c29be2+chromium-158.0.8127.18 already in vendor/cef`

- [ ] **Step 6: Commit**

```bash
git add cef.lock scripts/fetch-cef.sh scripts/build-cef-wrapper.sh
git commit -m "build: pin CEF 158.0.3 and add fetch and wrapper build scripts"
```

---

### Task 6: Xcode project, helper app and bundling

This task builds a launchable bundle with the CEF framework and the five sandboxed helpers. The app does nothing yet. Its `main.swift` only loads the CEF library and exits, which proves the bundle layout is right.

**Files:**
- Create: `project.yml`, `App/Info.plist`, `App/Helper/Info.plist`, `App/Helper/main.mm`
- Create: `scripts/bundle-cef.sh`, `Makefile`
- Create: `App/Sources/main.swift` (temporary version, replaced in Task 8)
- Create: `App/Sources/Engine/UsunBrowser-Bridging-Header.h`, `App/Sources/Engine/UBEngine.h`, `App/Sources/Engine/UBEngine.mm` (minimal; extended in Task 7)

- [ ] **Step 1: Create `project.yml`**

```yaml
name: UsunBrowser
options:
  deploymentTarget:
    macOS: "14.0"
  createIntermediateGroups: true
packages:
  UsunCore:
    path: Packages/UsunCore
settings:
  base:
    ARCHS: arm64
    MACOSX_DEPLOYMENT_TARGET: "14.0"
    CODE_SIGN_IDENTITY: "-"
    CODE_SIGN_STYLE: Manual
    DEVELOPMENT_TEAM: ""
    ENABLE_HARDENED_RUNTIME: NO
    ENABLE_USER_SCRIPT_SANDBOXING: NO
    ENABLE_DEBUG_DYLIB: NO
    CLANG_CXX_LANGUAGE_STANDARD: c++20
    CLANG_ENABLE_OBJC_ARC: YES
    GCC_ENABLE_CPP_RTTI: NO
    GCC_ENABLE_CPP_EXCEPTIONS: NO
    GCC_PREPROCESSOR_DEFINITIONS: ["$(inherited)", "NDEBUG=1", "CEF_USE_SANDBOX=1"]
    # System include path: silences warnings (e.g. -Wcomma) inside CEF's own headers.
    SYSTEM_HEADER_SEARCH_PATHS: ["$(SRCROOT)/vendor/cef"]
    LIBRARY_SEARCH_PATHS: ["$(SRCROOT)/vendor/cef/build/libcef_dll_wrapper"]
    MARKETING_VERSION: "0.1.0"
    CURRENT_PROJECT_VERSION: "1"
targets:
  UsunBrowserHelper:
    type: application
    platform: macOS
    sources:
      - path: App/Helper
        excludes: ["Info.plist"]
    settings:
      base:
        PRODUCT_NAME: "Usun Browser Helper"
        PRODUCT_BUNDLE_IDENTIFIER: dev.usun.browser.helper
        INFOPLIST_FILE: App/Helper/Info.plist
        GENERATE_INFOPLIST_FILE: NO
        OTHER_LDFLAGS: ["-lcef_dll_wrapper", "-framework AppKit"]
        SKIP_INSTALL: YES
  UsunBrowser:
    type: application
    platform: macOS
    sources:
      - path: App/Sources
      - path: icons/AppIcon.icns
        buildPhase: resources
    dependencies:
      - target: UsunBrowserHelper
        embed: false
        link: false
      - package: UsunCore
    settings:
      base:
        PRODUCT_NAME: "Usun Browser"
        PRODUCT_MODULE_NAME: UsunBrowser
        PRODUCT_BUNDLE_IDENTIFIER: dev.usun.browser
        INFOPLIST_FILE: App/Info.plist
        GENERATE_INFOPLIST_FILE: NO
        SWIFT_VERSION: "5.0"
        SWIFT_OBJC_BRIDGING_HEADER: App/Sources/Engine/UsunBrowser-Bridging-Header.h
        OTHER_LDFLAGS: ["-lcef_dll_wrapper", "-framework AppKit", "-framework IOSurface"]
    postBuildScripts:
      - name: Bundle CEF framework and helpers
        script: '"$SRCROOT/scripts/bundle-cef.sh"'
        basedOnDependencyAnalysis: false
schemes:
  UsunBrowser:
    build:
      targets:
        UsunBrowser: all
    run:
      config: Debug
```

- [ ] **Step 2: Create `App/Info.plist`**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key><string>en</string>
	<key>CFBundleDisplayName</key><string>Usun Browser</string>
	<key>CFBundleExecutable</key><string>$(EXECUTABLE_NAME)</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>CFBundleIdentifier</key><string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundleName</key><string>Usun Browser</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>$(MARKETING_VERSION)</string>
	<key>CFBundleVersion</key><string>$(CURRENT_PROJECT_VERSION)</string>
	<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
	<key>LSMinimumSystemVersion</key><string>$(MACOSX_DEPLOYMENT_TARGET)</string>
	<key>NSHighResolutionCapable</key><true/>
	<key>NSHumanReadableCopyright</key><string>© 2026 GaltOchir Davaa</string>
	<key>NSPrincipalClass</key><string>UBApplication</string>
	<key>NSSupportsAutomaticGraphicsSwitching</key><true/>
</dict>
</plist>
```

- [ ] **Step 3: Create `App/Helper/Info.plist`** (based on CEF's helper template)

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key><string>en</string>
	<key>CFBundleDisplayName</key><string>$(PRODUCT_NAME)</string>
	<key>CFBundleExecutable</key><string>$(EXECUTABLE_NAME)</string>
	<key>CFBundleIdentifier</key><string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundleName</key><string>$(PRODUCT_NAME)</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>$(MARKETING_VERSION)</string>
	<key>CFBundleVersion</key><string>$(CURRENT_PROJECT_VERSION)</string>
	<key>LSEnvironment</key>
	<dict>
		<key>MallocNanoZone</key><string>0</string>
	</dict>
	<key>LSFileQuarantineEnabled</key><true/>
	<key>LSMinimumSystemVersion</key><string>$(MACOSX_DEPLOYMENT_TARGET)</string>
	<key>LSUIElement</key><string>1</string>
	<key>NSSupportsAutomaticGraphicsSwitching</key><true/>
</dict>
</plist>
```

- [ ] **Step 4: Create `App/Helper/main.mm`**

```objc
// Entry point for every CEF sub-process (GPU, renderer, plugin, alerts).
// Order matters: sandbox first, then load the framework, then run the process.
#include "include/cef_app.h"
#include "include/cef_sandbox_mac.h"
#include "include/wrapper/cef_library_loader.h"

int main(int argc, char* argv[]) {
  CefScopedSandboxContext sandbox_context;
  if (!sandbox_context.Initialize(argc, argv)) {
    return 1;
  }

  CefScopedLibraryLoader library_loader;
  if (!library_loader.LoadInHelper()) {
    return 1;
  }

  CefMainArgs main_args(argc, argv);
  return CefExecuteProcess(main_args, nullptr, nullptr);
}
```

- [ ] **Step 5: Create `scripts/bundle-cef.sh`**

```bash
#!/bin/bash
# Xcode post-build phase for the UsunBrowser target.
# Copies Chromium Embedded Framework into the app (standard versioned layout, as
# CEF's COPY_MAC_FRAMEWORK cmake macro does) and creates the 5 helper apps CEF
# expects ("<App> Helper", "(GPU)", "(Renderer)", "(Plugin)", "(Alerts)").
set -euo pipefail

APP="${BUILT_PRODUCTS_DIR}/${WRAPPER_NAME}"
FW_DIR="$APP/Contents/Frameworks"
CEF_FW="${SRCROOT}/vendor/cef/Release/Chromium Embedded Framework.framework"
HELPER_SRC="${BUILT_PRODUCTS_DIR}/Usun Browser Helper.app"

[ -d "$CEF_FW" ] || { echo "error: CEF framework missing, run 'make cef'" >&2; exit 1; }
[ -d "$HELPER_SRC" ] || { echo "error: helper app missing at $HELPER_SRC" >&2; exit 1; }
# In archive/install builds (SKIP_INSTALL) the helper in BUILT_PRODUCTS_DIR can be
# a symlink; BSD cp -R would copy the link itself, so resolve the real bundle.
HELPER_SRC="$(cd "$HELPER_SRC" && pwd -P)"

mkdir -p "$FW_DIR"
# Chromium Embedded Framework.framework
# ├── Chromium Embedded Framework -> Versions/Current/Chromium Embedded Framework
# ├── Libraries -> Versions/Current/Libraries
# ├── Resources -> Versions/Current/Resources
# └── Versions/{A, Current -> A}
FW="$FW_DIR/Chromium Embedded Framework.framework"
if [ -d "$FW" ] && [ ! -d "$FW/Versions/A" ]; then
  rm -rf "$FW"  # replace an old flat copy
fi
mkdir -p "$FW/Versions/A"
rsync -a --delete "$CEF_FW/" "$FW/Versions/A/"
ln -sfn A "$FW/Versions/Current"
for item in "Chromium Embedded Framework" Libraries Resources; do
  ln -sfn "Versions/Current/$item" "$FW/$item"
done
codesign --force --sign - --timestamp=none "$FW"

rm -rf "$FW_DIR"/*Helper*.app
for suffix in "" " (GPU)" " (Renderer)" " (Plugin)" " (Alerts)"; do
  name="Usun Browser Helper${suffix}"
  dst="$FW_DIR/$name.app"
  cp -R "$HELPER_SRC" "$dst"
  [ ! -L "$dst" ] || { echo "error: $dst is a symlink, expected a copied bundle" >&2; exit 1; }
  if [ -n "$suffix" ]; then
    mv "$dst/Contents/MacOS/Usun Browser Helper" "$dst/Contents/MacOS/$name"
  fi
  id_suffix="$(echo "$suffix" | tr -d ' ()' | tr '[:upper:]' '[:lower:]')"
  bundle_id="dev.usun.browser.helper${id_suffix:+.$id_suffix}"
  plutil -replace CFBundleExecutable -string "$name" "$dst/Contents/Info.plist"
  plutil -replace CFBundleName -string "$name" "$dst/Contents/Info.plist"
  plutil -replace CFBundleDisplayName -string "$name" "$dst/Contents/Info.plist"
  plutil -replace CFBundleIdentifier -string "$bundle_id" "$dst/Contents/Info.plist"
  codesign --force --sign - --timestamp=none "$dst"
done
echo "Bundled CEF framework and 5 helpers into $APP"
```

- [ ] **Step 6: Create the minimal engine files**

`App/Sources/Engine/UBEngine.h`:

```objc
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Owns Chromium Embedded Framework for the whole app.
@interface UBEngine : NSObject

/// Loads Chromium Embedded Framework from the app bundle. Call this first.
+ (BOOL)loadLibrary;

@end

NS_ASSUME_NONNULL_END
```

`App/Sources/Engine/UBEngine.mm`:

```objc
#import "UBEngine.h"

#include <memory>

#include "include/wrapper/cef_library_loader.h"

namespace {
std::unique_ptr<CefScopedLibraryLoader> g_library_loader;
}  // namespace

@implementation UBEngine

+ (BOOL)loadLibrary {
  g_library_loader = std::make_unique<CefScopedLibraryLoader>();
  return g_library_loader->LoadInMain() ? YES : NO;
}

@end
```

`App/Sources/Engine/UsunBrowser-Bridging-Header.h`:

```objc
#import "UBEngine.h"
```

`App/Sources/main.swift` (temporary, replaced in Task 8):

```swift
import Foundation

if UBEngine.loadLibrary() {
    print("Usun Browser: CEF library loaded")
    exit(0)
} else {
    print("Usun Browser: could not load Chromium Embedded Framework")
    exit(1)
}
```

- [ ] **Step 7: Create the `Makefile`**

```make
APP := build/DerivedData/Build/Products/Debug/Usun Browser.app
XCODEGEN := vendor/tools/xcodegen/bin/xcodegen
CEF_WRAPPER := vendor/cef/build/libcef_dll_wrapper/libcef_dll_wrapper.a

.PHONY: tools cef project build run test smoke clean

tools:
	scripts/fetch-tools.sh

# Explicit rebuild of the CEF download and wrapper library.
cef: tools
	scripts/fetch-cef.sh
	scripts/build-cef-wrapper.sh

# Built on demand, so a fresh clone only needs `make build`.
$(CEF_WRAPPER): | tools
	scripts/fetch-cef.sh
	scripts/build-cef-wrapper.sh

project: tools
	$(XCODEGEN) generate

build: project $(CEF_WRAPPER)
	xcodebuild -project UsunBrowser.xcodeproj -scheme UsunBrowser -configuration Debug \
		-destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData -quiet build

run: build
	open "$(APP)"

test:
	cd Packages/UsunCore && swift test

smoke: build
	scripts/smoke.sh && SMOKE_PAGE=popup.html scripts/smoke.sh

clean:
	rm -rf build UsunBrowser.xcodeproj
```

Note: recipe lines in a Makefile must start with a **tab**, not spaces.

- [ ] **Step 8: Build and check the bundle layout**

Run: `chmod +x scripts/*.sh && make build`
Expected: the build succeeds, and the log includes `Bundled CEF framework and 5 helpers`.

Then run: `codesign --verify --deep --strict "build/DerivedData/Build/Products/Debug/Usun Browser.app"`
Expected: no output, exit status 0.

Then run: `ls "build/DerivedData/Build/Products/Debug/Usun Browser.app/Contents/Frameworks"`
Expected: exactly these six entries:
```
Chromium Embedded Framework.framework
Usun Browser Helper (Alerts).app
Usun Browser Helper (GPU).app
Usun Browser Helper (Plugin).app
Usun Browser Helper (Renderer).app
Usun Browser Helper.app
```

- [ ] **Step 9: Run the app binary to prove CEF loads**

Run: `"build/DerivedData/Build/Products/Debug/Usun Browser.app/Contents/MacOS/Usun Browser"`
Expected: `Usun Browser: CEF library loaded`, with exit code 0.

Also run: `codesign --verify --deep "build/DerivedData/Build/Products/Debug/Usun Browser.app" && echo signed-ok`
Expected: `signed-ok`

- [ ] **Step 10: Commit**

```bash
git add project.yml Makefile App scripts/bundle-cef.sh
git commit -m "build: Xcode project, sandboxed CEF helper and bundle assembly"
```

---

### Task 7: Engine bridge (Objective-C++)

**Files:**
- Create: `App/Sources/Engine/UBApplication.h`, `UBApplication.mm`
- Modify: `App/Sources/Engine/UBEngine.h`, `UBEngine.mm` (full versions below)
- Create: `UBEngine+Internal.h`, `UBProfileContext.h`, `UBProfileContext.mm`, `UBProfileContext+Internal.h`
- Create: `UBTab.h`, `UBTab.mm`, `UBTab+Internal.h`, `UBTabClient.h`, `UBTabClient.mm`
- Modify: `UsunBrowser-Bridging-Header.h`

There is no unit-test harness for this layer. It is verified by building in Step 13 and by the end-to-end smoke test in Task 9.

- [ ] **Step 1: `UBApplication.h`**

```objc
#import <AppKit/AppKit.h>

/// NSApplication subclass required by CEF (implements CefAppProtocol privately).
@interface UBApplication : NSApplication
@end
```

- [ ] **Step 2: `UBApplication.mm`**

```objc
#import "UBApplication.h"
#import "UBEngine.h"

#include "include/cef_application_mac.h"

@interface UBApplication () <CefAppProtocol>
@end

@implementation UBApplication {
  BOOL _handlingSendEvent;
}

- (BOOL)isHandlingSendEvent {
  return _handlingSendEvent;
}

- (void)setHandlingSendEvent:(BOOL)handlingSendEvent {
  _handlingSendEvent = handlingSendEvent;
}

- (void)sendEvent:(NSEvent*)event {
  CefScopedSendingEvent sendingEventScoper;
  [super sendEvent:event];
}

/// Quit must close every browser first; CEF then ends the message loop, and main.swift
/// posts willTerminate and tears down. The delegate may cancel quit first.
/// NSTerminateLater is treated as NSTerminateNow: nothing in the app defers quit yet,
/// and supporting it would need replyToApplicationShouldTerminate: as well.
- (void)terminate:(id)sender {
  id<NSApplicationDelegate> delegate = self.delegate;
  if ([delegate respondsToSelector:@selector(applicationShouldTerminate:)] &&
      [delegate applicationShouldTerminate:self] == NSTerminateCancel) {
    return;
  }
  [UBEngine closeAllTabsAndQuit];
}

@end
```

- [ ] **Step 3: Full `UBEngine.h`**

```objc
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Owns Chromium Embedded Framework for the whole app.
/// Call order: loadLibrary → (create UBApplication) → start… → runMessageLoop → shutdown.
@interface UBEngine : NSObject

/// Loads Chromium Embedded Framework from the app bundle. Call this first.
+ (BOOL)loadLibrary;

/// Initializes CEF. `rootCachePath` is CEF's root folder: each profile folder must be a
/// direct child of it, and Chromium also keeps its own files there (for example its
/// "Default" profile and "Local State").
/// `onReady` runs on the main thread once CEF's browser context is ready; create tabs only after it.
/// `onRelaunch` runs on the main thread when the app is launched again with the same root
/// while this instance is running (the new launch exits); bring the app forward in it.
/// Returns NO if CEF failed or wants an early exit; check `initializationExitCode` then.
+ (BOOL)startWithRootCachePath:(NSString*)rootCachePath
                       logFile:(NSString*)logFile
                       onReady:(void (^)(void))onReady
                    onRelaunch:(void (^)(void))onRelaunch;

/// CEF's exit code after `start…` returned NO (0 after a successful start).
+ (int)initializationExitCode;

/// YES if `start…` returned NO only because another instance using the same root is
/// already running and was told about this launch (a normal exit, not an error).
+ (BOOL)initializationHandedOffToRunningInstance;

/// Runs the CEF + AppKit event loop until quit.
+ (void)runMessageLoop;

/// Closes every open tab, then ends the message loop once all are closed.
/// If some tab has not closed after 3 seconds, the loop ends anyway.
+ (void)closeAllTabsAndQuit;

/// YES once `closeAllTabsAndQuit` has been called.
@property(class, nonatomic, readonly) BOOL isQuitting;

/// Shuts CEF down. Call after runMessageLoop returns.
+ (void)shutdown;

@end

NS_ASSUME_NONNULL_END
```

- [ ] **Step 4: `UBEngine+Internal.h`**

```objc
#import "UBEngine.h"

@class UBTab;

/// Used only by UBTab to register browsers that are still open.
@interface UBEngine ()
+ (void)tabDidOpen:(UBTab*)tab;
+ (void)tabDidClose:(UBTab*)tab;
@end
```

- [ ] **Step 5: Full `UBEngine.mm`**

```objc
#import "UBEngine+Internal.h"
#import "UBTab+Internal.h"

#include <crt_externs.h>
#include <memory>
#include <string>

#include "include/cef_app.h"
#include "include/wrapper/cef_library_loader.h"

namespace {

std::unique_ptr<CefScopedLibraryLoader> g_library_loader;
NSMutableSet<UBTab*>* g_open_tabs;  // strong: a tab stays alive until CEF says it closed
BOOL g_quitting = NO;
BOOL g_quit_loop_called = NO;

/// Seconds closeAllTabsAndQuit waits for tabs before ending the loop anyway.
constexpr int64_t kQuitWatchdogSeconds = 3;

/// Features that call home or advertise. Merged into any existing --disable-features.
constexpr char kDisabledFeatures[] =
    "MediaRouter,DialMediaRouteProvider,PrivacySandboxAdsAPIs,"
    "OptimizationHints,InterestFeedContentSuggestions";

void QuitMessageLoopOnce() {
  if (g_quit_loop_called) {
    return;
  }
  g_quit_loop_called = YES;
  CefQuitMessageLoop();
}

class UBApp : public CefApp, public CefBrowserProcessHandler {
 public:
  UBApp(void (^on_ready)(void), void (^on_relaunch)(void))
      : on_ready_(on_ready), on_relaunch_(on_relaunch) {}
  UBApp(const UBApp&) = delete;
  UBApp& operator=(const UBApp&) = delete;

  CefRefPtr<CefBrowserProcessHandler> GetBrowserProcessHandler() override {
    return this;
  }

  void OnBeforeCommandLineProcessing(
      const CefString& process_type,
      CefRefPtr<CefCommandLine> command_line) override {
    if (!process_type.empty()) {
      return;  // only the browser process
    }
    // Usun principles: no background calls home, no pings.
    command_line->AppendSwitch("disable-background-networking");
    command_line->AppendSwitch("disable-component-update");
    command_line->AppendSwitch("disable-domain-reliability");
    command_line->AppendSwitch("no-pings");

    std::string features = kDisabledFeatures;
    if (command_line->HasSwitch("disable-features")) {
      std::string existing = command_line->GetSwitchValue("disable-features");
      if (!existing.empty()) {
        features = existing + "," + features;
      }
    }
    command_line->AppendSwitchWithValue("disable-features", features);
  }

  void OnContextInitialized() override {
    if (on_ready_) {
      void (^ready)(void) = on_ready_;
      on_ready_ = nil;
      ready();
    }
  }

  bool OnAlreadyRunningAppRelaunch(CefRefPtr<CefCommandLine> command_line,
                                   const CefString& current_directory) override {
    // Handled: CEF's default would open a new Chrome-styled window.
    if (on_relaunch_) {
      on_relaunch_();
    }
    return true;
  }

 private:
  void (^on_ready_)(void);
  void (^on_relaunch_)(void);
  IMPLEMENT_REFCOUNTING(UBApp);
};

}  // namespace

@implementation UBEngine

+ (BOOL)loadLibrary {
  g_library_loader = std::make_unique<CefScopedLibraryLoader>();
  return g_library_loader->LoadInMain() ? YES : NO;
}

+ (BOOL)startWithRootCachePath:(NSString*)rootCachePath
                       logFile:(NSString*)logFile
                       onReady:(void (^)(void))onReady
                    onRelaunch:(void (^)(void))onRelaunch {
  [[NSFileManager defaultManager] createDirectoryAtPath:rootCachePath
                            withIntermediateDirectories:YES
                                             attributes:nil
                                                  error:nil];
  g_open_tabs = [NSMutableSet set];

  CefMainArgs main_args(*_NSGetArgc(), *_NSGetArgv());
  CefSettings settings;
  settings.no_sandbox = false;
  settings.persist_session_cookies = true;
  settings.log_severity = LOGSEVERITY_WARNING;
  CefString(&settings.root_cache_path) = rootCachePath.UTF8String;
  CefString(&settings.log_file) = logFile.UTF8String;

  CefRefPtr<UBApp> app(new UBApp(onReady, onRelaunch));
  return CefInitialize(main_args, settings, app.get(), nullptr) ? YES : NO;
}

+ (int)initializationExitCode {
  return CefGetExitCode();
}

+ (BOOL)initializationHandedOffToRunningInstance {
  return CefGetExitCode() == CEF_RESULT_CODE_NORMAL_EXIT_PROCESS_NOTIFIED;
}

+ (void)runMessageLoop {
  CefRunMessageLoop();
  // However the loop ended, a pending watchdog must never call CefQuitMessageLoop
  // now (during or after CefShutdown).
  g_quit_loop_called = YES;
}

+ (void)closeAllTabsAndQuit {
  if (g_quitting) {
    return;
  }
  g_quitting = YES;
  if (g_open_tabs.count == 0) {
    QuitMessageLoopOnce();
    return;
  }
  for (UBTab* tab in [g_open_tabs allObjects]) {
    [tab close];
  }
  // A browser that never reports OnBeforeClose must not keep the app running.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kQuitWatchdogSeconds * NSEC_PER_SEC),
                 dispatch_get_main_queue(), ^{
                   if (g_quit_loop_called) {
                     return;
                   }
                   NSMutableArray<NSString*>* stuck = [NSMutableArray array];
                   for (UBTab* tab in g_open_tabs) {
                     [stuck addObject:tab.url];
                   }
                   NSLog(@"Usun: %lu tab(s) did not close in time, quitting anyway: %@",
                         (unsigned long)stuck.count, stuck);
                   QuitMessageLoopOnce();
                 });
}

+ (BOOL)isQuitting {
  return g_quitting;
}

+ (void)shutdown {
  // Tabs still registered here (watchdog quit, SIGTERM, quit before ready) still hold
  // CEF objects: release them now, not at exit() after libcef is gone.
  for (UBTab* tab in g_open_tabs) {
    [tab releaseEngineObjects];
  }
  [g_open_tabs removeAllObjects];
  CefShutdown();
  g_open_tabs = nil;
  g_library_loader.reset();
}

+ (void)tabDidOpen:(UBTab*)tab {
  [g_open_tabs addObject:tab];
  if (g_quitting) {
    [tab close];  // created during quit: close it right away
  }
}

+ (void)tabDidClose:(UBTab*)tab {
  [g_open_tabs removeObject:tab];
  if (g_quitting && g_open_tabs.count == 0) {
    QuitMessageLoopOnce();
  }
}

@end
```

- [ ] **Step 6: `UBProfileContext.h`**

```objc
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// One isolated browsing profile: its own cookies, storage, cache and logins.
@interface UBProfileContext : NSObject

/// `cachePath` must be a direct child of the root cache path passed to UBEngine; anywhere
/// else Chromium logs "Cannot create profile" and silently uses an in-memory profile.
/// Its name must not be "Default" (any case): that is Chromium's own profile folder.
/// Returns nil if CEF cannot create the request context.
- (nullable instancetype)initWithCachePath:(NSString*)cachePath NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property(nonatomic, readonly, copy) NSString* cachePath;

@end

NS_ASSUME_NONNULL_END
```

- [ ] **Step 7: `UBProfileContext+Internal.h` and `UBProfileContext.mm`**

`UBProfileContext+Internal.h`:

```objc
#import "UBProfileContext.h"

#include "include/cef_request_context.h"

@interface UBProfileContext ()
- (CefRefPtr<CefRequestContext>)requestContext;
@end
```

`UBProfileContext.mm`:

```objc
#import "UBProfileContext+Internal.h"

#include "include/cef_request_context_handler.h"

@implementation UBProfileContext {
  CefRefPtr<CefRequestContext> _requestContext;
}

- (nullable instancetype)initWithCachePath:(NSString*)cachePath {
  if (!(self = [super init])) {
    return nil;
  }
  _cachePath = [cachePath copy];
  [[NSFileManager defaultManager] createDirectoryAtPath:cachePath
                            withIntermediateDirectories:YES
                                             attributes:nil
                                                  error:nil];
  CefRequestContextSettings settings;
  CefString(&settings.cache_path) = cachePath.UTF8String;
  settings.persist_session_cookies = true;
  _requestContext = CefRequestContext::CreateContext(settings, nullptr);
  if (!_requestContext) {
    return nil;
  }
  return self;
}

- (CefRefPtr<CefRequestContext>)requestContext {
  return _requestContext;
}

@end
```

- [ ] **Step 8: `UBTab.h`**

```objc
#import <AppKit/AppKit.h>

@class UBProfileContext;
@class UBTab;

NS_ASSUME_NONNULL_BEGIN

@protocol UBTabDelegate <NSObject>
/// Called on the main thread whenever url, title, loading or history state changes.
- (void)tabDidChangeState:(UBTab*)tab;
@optional
/// Called on the main thread once the browser has closed, for any reason (tab closed,
/// app quitting, or Chromium closing it). The tab is dead afterwards.
- (void)tabDidClose:(UBTab*)tab;
@end

/// One Chromium browser. Put `view` in a window; it fills whatever frame you give it.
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

- (void)loadURL:(NSString*)url;
- (void)goBack;
- (void)goForward;
- (void)reload;
- (void)stopLoading;
/// Closes the browser. Safe to call more than once.
- (void)close;

@end

NS_ASSUME_NONNULL_END
```

- [ ] **Step 9: `UBTab+Internal.h`**

```objc
#import "UBTab.h"

#include "include/cef_browser.h"

/// Callbacks from UBTabClient (CEF's UI thread = the main thread).
@interface UBTab ()
@property(nonatomic, readwrite, copy) NSString* url;
@property(nonatomic, readwrite, copy) NSString* title;
@property(nonatomic, readwrite) BOOL isLoading;
@property(nonatomic, readwrite) BOOL canGoBack;
@property(nonatomic, readwrite) BOOL canGoForward;

- (void)browserCreated:(CefRefPtr<CefBrowser>)browser;
- (void)browserClosed;
/// Called by UBEngine just before CefShutdown for a tab whose browser never reported
/// closing: drops the CEF objects so nothing is released after libcef is torn down.
- (void)releaseEngineObjects;
- (void)stateChanged;
@end
```

- [ ] **Step 10: `UBTabClient.h` and `UBTabClient.mm`**

`UBTabClient.h`:

```objc
#pragma once

#include "include/cef_client.h"

@class UBTab;

/// Receives CEF callbacks for one UBTab and forwards them to it.
/// It serves exactly one browser: the first one created with it. Callbacks for any
/// other browser are ignored (popups are cancelled, so there should never be one).
class UBTabClient : public CefClient,
                    public CefLifeSpanHandler,
                    public CefLoadHandler,
                    public CefDisplayHandler {
 public:
  explicit UBTabClient(UBTab* tab) : tab_(tab) {}
  UBTabClient(const UBTabClient&) = delete;
  UBTabClient& operator=(const UBTabClient&) = delete;

  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }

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

  // CefLoadHandler
  void OnLoadingStateChange(CefRefPtr<CefBrowser> browser,
                            bool isLoading,
                            bool canGoBack,
                            bool canGoForward) override;

 private:
  /// True only for the browser recorded in OnAfterCreated.
  bool IsOwnBrowser(CefRefPtr<CefBrowser> browser) const {
    return browser_id_ != 0 && browser->GetIdentifier() == browser_id_;
  }

  __weak UBTab* tab_;
  int browser_id_ = 0;  // CEF browser ids start at 1; 0 = not created yet
  IMPLEMENT_REFCOUNTING(UBTabClient);
};
```

`UBTabClient.mm`:

```objc
#import "UBTabClient.h"
#import "UBTab+Internal.h"

#include "include/cef_parser.h"

namespace {
NSString* ToNSString(const CefString& value) {
  return [NSString stringWithUTF8String:value.ToString().c_str()] ?: @"";
}

/// Only web pages (and a blank page) may replace the tab's page from a popup request.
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
  // Never let CEF create a native popup: by default it would share this client,
  // and a second browser here would break the one-browser-per-tab model.
  // A popup the user asked for opens in this tab if it is a web page; plan 2
  // makes it a new tab.
  if (user_gesture && !target_url.empty() && IsAllowedPopupURL(target_url) &&
      IsOwnBrowser(browser)) {
    browser->GetMainFrame()->LoadURL(target_url);
  }
  return true;  // cancel the popup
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
    tab_.url = ToNSString(url);
    [tab_ stateChanged];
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
```

- [ ] **Step 11: `UBTab.mm`**

```objc
#import "UBTab+Internal.h"
#import "UBEngine+Internal.h"
#import "UBProfileContext+Internal.h"
#import "UBTabClient.h"

@implementation UBTab {
  CefRefPtr<UBTabClient> _client;
  CefRefPtr<CefBrowser> _browser;
  NSString* _pendingURL;
  BOOL _closing;
}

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
    _browser->GetMainFrame()->LoadURL(url.UTF8String);
  } else {
    _pendingURL = [url copy];
  }
}

- (void)goBack {
  if (_browser) _browser->GoBack();
}

- (void)goForward {
  if (_browser) _browser->GoForward();
}

- (void)reload {
  if (_browser) _browser->Reload();
}

- (void)stopLoading {
  if (_browser) _browser->StopLoad();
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

@end
```

- [ ] **Step 12: Update `UsunBrowser-Bridging-Header.h`**

```objc
#import "UBApplication.h"
#import "UBEngine.h"
#import "UBProfileContext.h"
#import "UBTab.h"
```

- [ ] **Step 13: Build**

Run: `make build`
Expected: the build succeeds. The temporary `main.swift` still only calls `loadLibrary`, so this step proves the bridge compiles and links against `libcef_dll_wrapper.a`.

If linking fails with undefined `cef_*` symbols, check that `LIBRARY_SEARCH_PATHS` points at `vendor/cef/build/libcef_dll_wrapper`. If it fails with C++ ABI errors (typeinfo or exceptions), check that `GCC_ENABLE_CPP_RTTI` and `GCC_ENABLE_CPP_EXCEPTIONS` are `NO`.

- [ ] **Step 14: Commit**

```bash
git add App/Sources/Engine
git commit -m "feat(engine): Objective-C++ bridge for CEF engine, profiles and tabs"
```

---

### Task 8: Swift app shell (window, sidebar, menu)

**Files:**
- Create: `App/Sources/Theme.swift`, `TabViewModel.swift`, `SidebarView.swift`, `BrowserWindowController.swift`, `MainMenu.swift`, `AppDelegate.swift`
- Modify: `App/Sources/main.swift` (full replacement)

- [ ] **Step 1: `Theme.swift`** (values from the spec, §5)

```swift
import AppKit
import SwiftUI

/// Usun palette, shared with Usun Terminal.
enum Theme {
    static let sidebarWidth: CGFloat = 240
    static let contentInset: CGFloat = 8

    static let background = Color(hex: 0x0E0F13)
    static let panel = Color(hex: 0x14151B)
    static let border = Color(hex: 0x23252E)
    static let foreground = Color(hex: 0xD9DCE5)
    static let muted = Color(hex: 0x7A8093)
    static let dim = Color(hex: 0x555A6A)
    static let red = Color(hex: 0xFF6B6B)
    /// First profile color; plan 2 makes this per profile.
    static let defaultAccent = Color(hex: 0xF5A524)

    static let nsBackground = NSColor(hex: 0x0E0F13)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// Window frame tinted with the profile color (13% at the top, 5% at the bottom, over `panel`).
struct ProfileBackground: View {
    let accent: Color

    var body: some View {
        LinearGradient(colors: [accent.opacity(0.13), accent.opacity(0.05)], startPoint: .top, endPoint: .bottom)
            .background(Theme.panel)
            .ignoresSafeArea()
    }
}
```

- [ ] **Step 2: `TabViewModel.swift`**

```swift
import Foundation

/// SwiftUI-observable mirror of one UBTab's state.
final class TabViewModel: NSObject, ObservableObject, UBTabDelegate {
    let tab: UBTab

    @Published private(set) var url = ""
    @Published private(set) var title = ""
    @Published private(set) var isLoading = false
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false

    /// Called once the tab's browser has closed (it can no longer show anything).
    var onTabClosed: (() -> Void)?

    init(tab: UBTab) {
        self.tab = tab
        super.init()
        tab.delegate = self
        refresh()
    }

    var displayTitle: String {
        title.isEmpty ? url : title
    }

    func tabDidChangeState(_ tab: UBTab) {
        refresh()
    }

    func tabDidClose(_ tab: UBTab) {
        onTabClosed?()
    }

    private func refresh() {
        if url != tab.url { url = tab.url }
        if title != tab.title { title = tab.title }
        if isLoading != tab.isLoading { isLoading = tab.isLoading }
        if canGoBack != tab.canGoBack { canGoBack = tab.canGoBack }
        if canGoForward != tab.canGoForward { canGoForward = tab.canGoForward }
    }
}
```

- [ ] **Step 3: `SidebarView.swift`**

```swift
import SwiftUI
import UsunCore

struct SidebarView: View {
    @ObservedObject var tab: TabViewModel
    let resolver: AddressResolver

    @State private var address = ""
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Shares the top row with the window's traffic lights (they sit on the left).
            HStack(spacing: 2) {
                Spacer()
                NavButton(symbol: "chevron.left", help: "Back (⌘[)", enabled: tab.canGoBack) {
                    tab.tab.goBack()
                }
                NavButton(symbol: "chevron.right", help: "Forward (⌘])", enabled: tab.canGoForward) {
                    tab.tab.goForward()
                }
                NavButton(
                    symbol: tab.isLoading ? "xmark" : "arrow.clockwise",
                    help: tab.isLoading ? "Stop" : "Reload (⌘R)",
                    enabled: true
                ) {
                    tab.isLoading ? tab.tab.stopLoading() : tab.tab.reload()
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

            TabRow(title: tab.displayTitle, isLoading: tab.isLoading)

            Spacer()
        }
        .padding(.top, 6)
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onReceive(tab.$url) { newURL in
            if !addressFocused { address = newURL }
        }
    }

    private func submitAddress() {
        guard let url = resolver.resolve(address) else { return }
        tab.tab.loadURL(url.absoluteString)
        addressFocused = false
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

private struct TabRow: View {
    let title: String
    let isLoading: Bool

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if isLoading {
                    ProgressView().controlSize(.small).scaleEffect(0.6)
                } else {
                    Image(systemName: "globe")
                }
            }
            .frame(width: 16, height: 16)
            .foregroundColor(Theme.muted)

            Text(title.isEmpty ? "New Tab" : title)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundColor(Theme.foreground)

            Spacer(minLength: 0)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.10)))
    }
}
```

- [ ] **Step 4: `BrowserWindowController.swift`**

```swift
import AppKit
import SwiftUI
import UsunCore

/// One browser window: tinted frame, sidebar on the left, the tab's web view inset on the right.
final class BrowserWindowController: NSWindowController, NSWindowDelegate {
    let tabModel: TabViewModel
    var onClose: (() -> Void)?
    private var windowIsOpen = true

    init(profile: UBProfileContext, startURL: URL, resolver: AddressResolver) {
        let tab = UBTab(url: startURL.absoluteString, profile: profile)
        tabModel = TabViewModel(tab: tab)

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
        // Plan 1 has one tab per window: if its browser dies on its own, the window goes too.
        tabModel.onTabClosed = { [weak self] in
            DispatchQueue.main.async { self?.tabDidDie() }
        }
        window.contentView = makeContent(tab: tab, resolver: resolver)
        window.setFrameAutosaveName("UsunBrowserWindow")
        if !window.setFrameUsingName("UsunBrowserWindow") {
            window.center()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    private func makeContent(tab: UBTab, resolver: AddressResolver) -> NSView {
        let root = NSView()

        let background = NSHostingView(rootView: ProfileBackground(accent: Theme.defaultAccent))
        let sidebar = NSHostingView(rootView: SidebarView(tab: tabModel, resolver: resolver))
        let web = tab.view
        web.wantsLayer = true
        web.layer?.cornerRadius = 8
        web.layer?.masksToBounds = true

        for view in [background, sidebar, web] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }

        let inset = Theme.contentInset
        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            background.topAnchor.constraint(equalTo: root.topAnchor),
            background.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: Theme.sidebarWidth),

            web.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            web.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -inset),
            web.topAnchor.constraint(equalTo: root.topAnchor, constant: inset),
            web.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -inset),
        ])
        return root
    }

    // MARK: Menu actions (reached through the responder chain)

    @objc func usunGoBack(_ sender: Any?) { tabModel.tab.goBack() }
    @objc func usunGoForward(_ sender: Any?) { tabModel.tab.goForward() }
    @objc func usunReload(_ sender: Any?) { tabModel.tab.reload() }

    private func tabDidDie() {
        guard windowIsOpen, !UBEngine.isQuitting else { return }
        window?.close()
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        windowIsOpen = false
        tabModel.tab.close()
        // Let AppKit finish closing before the owner drops this controller.
        DispatchQueue.main.async { [weak self] in
            self?.onClose?()
        }
    }
}
```

- [ ] **Step 5: `MainMenu.swift`**

```swift
import AppKit

/// The menu bar. ⌘W closes the window for now (one tab per window); plan 2 makes it close the tab.
enum MainMenu {
    static func make() -> NSMenu {
        let main = NSMenu()

        let app = submenu(in: main, title: "Usun Browser")
        app.addItem(withTitle: "About Usun Browser",
                    action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Usun Browser", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Hide Others",
                    action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All",
                    action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Usun Browser",
                    action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let edit = submenu(in: main, title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
            .keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let view = submenu(in: main, title: "View")
        view.addItem(withTitle: "Reload Page",
                     action: #selector(BrowserWindowController.usunReload(_:)), keyEquivalent: "r")
        view.addItem(withTitle: "Back",
                     action: #selector(BrowserWindowController.usunGoBack(_:)), keyEquivalent: "[")
        view.addItem(withTitle: "Forward",
                     action: #selector(BrowserWindowController.usunGoForward(_:)), keyEquivalent: "]")

        let window = submenu(in: main, title: "Window")
        window.addItem(withTitle: "Minimize",
                       action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Close Window",
                       action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.windowsMenu = window

        return main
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

- [ ] **Step 6: `AppDelegate.swift`**

```swift
import AppKit
import UsunCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let paths: AppPaths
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

        // Plan 2 replaces this single profile with the ProfileStore.
        // Not "default": Chromium keeps its own "Default" profile in the same folder,
        // and APFS is case-insensitive (AppPaths.isValidProfileID rejects it).
        guard let profile = UBProfileContext(cachePath: paths.profileDirectory(id: "personal").path) else {
            // Never fall back to an in-memory profile: the user would lose everything they do.
            failToOpenProfile()
            return
        }
        self.profile = profile

        // about:blank so launching the app connects to nothing; typed searches still work.
        let smoke = SmokeConfig(environment: ProcessInfo.processInfo.environment)
        let startURL = smoke?.url ?? URL(string: "about:blank")!

        let controller = BrowserWindowController(
            profile: profile,
            startURL: startURL,
            resolver: AddressResolver(searchEngine: .google)
        )
        guard !controller.tabModel.tab.isClosed else {
            // CEF could not create the browser: a window would stay blank forever.
            showFatalAlert(
                "Usun Browser could not open a browser tab",
                detail: "Chromium could not create a browser. See the log for details:\n\(paths.cefLog.path)"
            )
            return
        }
        controller.onClose = { [weak self, weak controller] in
            self?.windowControllers.removeAll { $0 === controller }
        }
        windowControllers.append(controller)
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)

        if let smoke {
            let runner = SmokeRunner(config: smoke, tab: controller.tabModel)
            smokeRunner = runner
            runner.start()
        }
    }

    /// Another launch with the same data folder was handed to this instance: come forward.
    func bringToFront() {
        NSApp.activate(ignoringOtherApps: true)
        windowControllers.first?.window?.makeKeyAndOrderFront(nil)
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
    }

    private func failToOpenProfile() {
        showFatalAlert(
            "Usun Browser could not open your profile",
            detail: "The profile folder could not be opened:\n\(paths.profileDirectory(id: "personal").path)"
        )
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

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
```

- [ ] **Step 7: `SmokeRunner.swift`** (needed by AppDelegate; used in Task 9)

```swift
import AppKit
import Combine
import UsunCore

/// Waits for the smoke page to set its success title, writes the result, then quits.
final class SmokeRunner {
    private let config: SmokeConfig
    private let tab: TabViewModel
    private let started = Date()
    private var cancellable: AnyCancellable?
    private var finished = false

    init(config: SmokeConfig, tab: TabViewModel) {
        self.config = config
        self.tab = tab
    }

    func start() {
        // @Published emits the new value before the property changes, so use the emitted value.
        cancellable = tab.$title.sink { [weak self] title in
            guard let self, title == self.config.expectedTitle else { return }
            self.finish(ok: true, title: title)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + config.timeout) { [weak self] in
            guard let self else { return }
            self.finish(ok: false, title: self.tab.title)
        }
    }

    private func finish(ok: Bool, title: String) {
        guard !finished else { return }
        finished = true
        // Only the tab's own window may be on screen: anything else is a stray popup.
        let strays = NSApp.windows.filter { $0.isVisible && $0 !== tab.tab.view.window }
        if !strays.isEmpty {
            NSLog("Usun smoke: \(strays.count) unexpected window(s) open: \(strays.map { $0.frame })")
        }
        let result = SmokeConfig.Result(
            ok: ok && strays.isEmpty,
            title: title,
            url: tab.url,
            elapsedMs: Int(Date().timeIntervalSince(started) * 1000)
        )
        do {
            try config.write(result)
        } catch {
            NSLog("Usun smoke: could not write result: \(error)")
        }
        // Not from inside the publisher callback: quit on the next run-loop turn.
        DispatchQueue.main.async {
            NSApp.terminate(nil)
        }
    }
}
```

- [ ] **Step 8: Replace `main.swift`**

```swift
import AppKit
import UsunCore

// 1. Load Chromium Embedded Framework from Contents/Frameworks.
guard UBEngine.loadLibrary() else {
    FileHandle.standardError.write(Data("Usun Browser: could not load Chromium Embedded Framework\n".utf8))
    exit(1)
}

// 2. CEF requires our NSApplication subclass to exist before CefInitialize.
let app = UBApplication.shared
app.setActivationPolicy(.regular)

let paths = AppPaths.standard()
let delegate = AppDelegate(paths: paths)
app.delegate = delegate

// 3. Start CEF; windows open once its context is ready.
//    CEF's root is the Profiles folder: Chromium only gives a profile its own disk storage
//    when its folder is a direct child of the root (otherwise it silently goes in-memory).
//    A second launch with the same root hands itself to the running instance (onRelaunch
//    there) and CEF returns false here with a normal exit code: leave quietly.
let started = UBEngine.start(
    withRootCachePath: paths.cefRootCachePath.path,
    logFile: paths.cefLog.path,
    onReady: { delegate.engineDidBecomeReady() },
    onRelaunch: { delegate.bringToFront() }
)
guard started else {
    if UBEngine.initializationHandedOffToRunningInstance() {
        exit(0)
    }
    let code = UBEngine.initializationExitCode()
    FileHandle.standardError.write(Data("Usun Browser: CEF failed to initialize (exit code \(code))\n".utf8))
    exit(1)
}

// 4. Run until quit (⌘Q closes every tab first), then shut CEF down.
UBEngine.runMessageLoop()

// 5. AppKit's own terminate: never ran (UBApplication ends the loop instead), so do its
//    last steps here: tell observers, release every window, tab and profile, then stop CEF.
NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: app)
delegate.tearDown()
UBEngine.shutdown()
```

- [ ] **Step 9: Build and run**

Run: `make run`
Expected: a dark Usun window opens with the amber-tinted frame and the sidebar (traffic lights, then ‹ › ⟳ on the right). The inset, rounded web view shows a blank page (`about:blank`: launching connects to nothing), and the tab row shows "about:blank".

- [ ] **Step 10: Manual checks** (record the results in the commit message body)

1. Click the address field, type `example.com` and press Enter. "Example Domain" loads and the field shows `https://example.com/`.
2. Type `hello world` and press Enter. A Google search for "hello world" loads.
3. Press ⌘[. You go back to Example Domain, and the back button becomes enabled or disabled correctly.
4. Click a link near the **top edge** of a page. It works, so the transparent title bar isn't swallowing clicks.
5. ⌘C / ⌘V work in the address field and on web text.
6. Press ⌘Q. The app quits within about a second. Then `pgrep -fl "Usun Browser Helper"` prints nothing, and `ls ~/Library/Logs/DiagnosticReports | grep -i usun` shows no new crash reports.
7. Relaunch with `make run`. The window reopens at the same size and position.
8. With the app running, run `make run` again. No second window or Chrome-styled window appears; the running app comes forward.
9. Drag inside the web page (select text). The window does not move; only the title-bar strip drags it.

- [ ] **Step 11: Commit**

```bash
git add App/Sources
git commit -m "feat(app): Usun window with sidebar, address field and one Chromium tab"
```

---

### Task 9: End-to-end smoke test

**Files:**
- Create: `tests/Fixtures/smoke.html`, `tests/Fixtures/popup.html`, `scripts/smoke.sh`

- [ ] **Step 1: Create `tests/Fixtures/smoke.html`**

The title is set by JavaScript, so a passing result proves that the sandboxed renderer helper started and ran the script.

```html
<!doctype html>
<html>
<head>
  <meta charset="utf-8">
  <title>Loading</title>
</head>
<body>
  <p>Usun Browser smoke test</p>
  <script>document.title = "Usun Smoke OK";</script>
</body>
</html>
```

Also create `tests/Fixtures/popup.html`. It opens two popups without a user gesture, then reports success. The tab must cancel both (`OnBeforePopup`), keep its own URL, open no other window and still quit cleanly. Before the fix, CEF gave the popups our client and the tab ended up reporting `about:blank#second`.

```html
<!doctype html>
<html>
<head>
  <meta charset="utf-8">
  <title>Loading</title>
</head>
<body>
  <p>Usun Browser popup smoke test</p>
  <script>
    // Two popups without a user gesture. The tab must cancel both, keep showing this
    // page, and still quit cleanly. (A popup that took over the tab would change the
    // reported URL or leave a browser open at quit.)
    window.open("about:blank");

    const a = document.createElement("a");
    a.href = "about:blank#second";
    a.target = "_blank";
    document.body.appendChild(a);
    a.click();

    // Give any popup time to be created before reporting success.
    setTimeout(() => { document.title = "Usun Smoke OK"; }, 500);
  </script>
</body>
</html>
```

- [ ] **Step 2: Create `scripts/smoke.sh`**

```bash
#!/bin/bash
# Launches the built app against a local page with a throwaway data folder and
# checks that the page's JavaScript ran (title becomes "Usun Smoke OK").
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/DerivedData/Build/Products/Debug/Usun Browser.app"
[ -d "$APP" ] || { echo "App not built: run 'make build'" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
OUT="$WORK/smoke.json"
# SMOKE_PAGE picks the page in tests/Fixtures (default smoke.html).
PAGE="${SMOKE_PAGE:-smoke.html}"
[ -f "$ROOT/tests/Fixtures/$PAGE" ] || { echo "No such fixture: tests/Fixtures/$PAGE" >&2; exit 1; }
echo "Smoke page: $PAGE"
# --disable-popup-blocking: Chromium's popup blocker would drop popup.html's popups
# (no user gesture) before CEF sees them, and the test would prove nothing. With it
# they reach UBTabClient::OnBeforePopup, which must cancel them.

# SMOKE_EXPECT / SMOKE_TIMEOUT let you prove the check can fail (see Task 9, Step 4).
USUN_DATA_ROOT="$WORK/data" \
USUN_SMOKE_URL="file://$ROOT/tests/Fixtures/$PAGE" \
USUN_SMOKE_TITLE="${SMOKE_EXPECT:-Usun Smoke OK}" \
USUN_SMOKE_OUT="$OUT" \
USUN_SMOKE_TIMEOUT="${SMOKE_TIMEOUT:-30}" \
  "$APP/Contents/MacOS/Usun Browser" --disable-popup-blocking >"$WORK/app.log" 2>&1 &
PID=$!

for _ in $(seq 1 90); do
  [ -f "$OUT" ] && break
  sleep 0.5
done
for _ in $(seq 1 20); do
  kill -0 "$PID" 2>/dev/null || break
  sleep 0.5
done
if kill -0 "$PID" 2>/dev/null; then
  echo "App did not quit after the smoke test" >&2
  kill "$PID"
  exit 1
fi

if [ ! -f "$OUT" ]; then
  echo "No result written. App log:" >&2
  cat "$WORK/app.log" >&2
  exit 1
fi

cat "$OUT"; echo
# Chromium's code-sign-clone-cleanup helper outlives the browser by design for a
# moment (it deletes the bundle clone once the browser exits), so allow 5 s.
for _ in $(seq 1 20); do
  pgrep -f "$APP/Contents/Frameworks/Usun Browser Helper" >/dev/null || break
  sleep 0.25
done
if pgrep -fl "$APP/Contents/Frameworks/Usun Browser Helper" >&2; then
  echo "Leftover helper processes" >&2
  exit 1
fi
if ! grep -q '"ok":true' "$OUT"; then
  echo "Smoke result is not ok. App log:" >&2
  cat "$WORK/app.log" >&2
  exit 1
fi
# The tab must still show the page it loaded (a popup must not have taken it over).
# JSONEncoder writes "/" as "\/", so match the file name only.
if ! grep -q "\"url\":\"[^\"]*$PAGE\"" "$OUT"; then
  echo "Tab URL is not $PAGE (did something take over the tab?)" >&2
  exit 1
fi

# Pages also load in an in-memory profile, so check that Chromium really stored the
# profile on disk ("Preferences" is written only for an on-disk profile).
PROFILE="$WORK/data/Profiles/personal"
if [ ! -f "$PROFILE/Preferences" ]; then
  echo "Profile was not persisted (in-memory profile?)" >&2
  ls -la "$PROFILE" >&2 2>/dev/null || echo "($PROFILE does not exist)" >&2
  exit 1
fi
echo "SMOKE PASS"
```

- [ ] **Step 3: Run it**

Run: `chmod +x scripts/smoke.sh && make smoke` (runs `smoke.html`, then `SMOKE_PAGE=popup.html`)
Expected: a window flashes briefly twice and the script prints:
```
Smoke page: smoke.html
{"elapsedMs":<number>,"ok":true,"title":"Usun Smoke OK","url":"file:\/\/\/Users\/galt\/galt-tools\/browser\/tests\/Fixtures\/smoke.html"}
SMOKE PASS
Smoke page: popup.html
{"elapsedMs":<number>,"ok":true,"title":"Usun Smoke OK","url":"file:\/\/\/Users\/galt\/galt-tools\/browser\/tests\/Fixtures\/popup.html"}
SMOKE PASS
```

- [ ] **Step 4: Prove the test can fail**

Run: `SMOKE_EXPECT="Wrong Title" SMOKE_TIMEOUT=3 scripts/smoke.sh; echo "exit=$?"`
Expected: after about 3 seconds the result shows `"ok":false,"title":"Usun Smoke OK"` and the last line is `exit=1`. This proves the check really compares titles.

To prove the popup check works, make `UBTabClient::OnBeforePopup` return `false`, run `make build && SMOKE_PAGE=popup.html scripts/smoke.sh`, and expect `"ok":false` with the app log line `Usun smoke: 2 unexpected window(s) open`. Then undo the change.

- [ ] **Step 5: Commit**

```bash
git add tests scripts/smoke.sh
git commit -m "test: end-to-end smoke test for CEF window and sandboxed renderer"
```

---

### Task 10: README

**Files:**
- Create: `README.md`

- [ ] **Step 1: Write `README.md`** (plan 6 expands this to match Terminal's README)

````markdown
<div align="center">

<img src="icons/app-icon-512.png" width="128" alt="Usun Browser icon" />

# Usun Browser

**A calm, private browser with your Profiles in a sidebar.**

`macOS` · `Swift` · `Chromium (CEF)` · `English / Монгол`

</div>

---

Usun Browser is the second app in the **Usun** family, after Usun Terminal. It shares the
same design, the same Profiles idea and the same principles: no accounts, no telemetry,
no AI unless you turn it on, and your data stays on your Mac.

> Status: early development (plan 1 of 6, the foundation). One window, one tab, a sidebar
> with back, forward, reload and an address field that understands URLs and searches.

## Getting started

**Requirements:** macOS 14+ on Apple Silicon, Xcode 27+. No Homebrew needed.

```bash
make run      # first run downloads the build tools and Chromium, then builds and opens the app
make test     # unit tests for the Swift core
make smoke    # end-to-end: launches the app on local pages and checks they rendered
```

The first `make run` downloads pinned, checksum-verified copies of cmake, xcodegen
(`tools.lock`) and Chromium Embedded Framework (`cef.lock`) into `vendor/`. After that,
builds take seconds. The built app is at
`build/DerivedData/Build/Products/Debug/Usun Browser.app`.

| Command | What it does |
|---|---|
| `make tools` | Download cmake and xcodegen into `vendor/tools` |
| `make cef` | Download CEF again and rebuild its C++ wrapper library |
| `make build` | Generate the Xcode project and build the app |
| `make clean` | Remove `build/` and the generated Xcode project (keeps `vendor/`) |

## How it works

```
Usun Browser.app (Swift)
  UI          SwiftUI + AppKit          App/Sources/
  Core        pure Swift, tested        Packages/UsunCore/
  Engine      Objective-C++ bridge      App/Sources/Engine/
  Chromium    CEF 158, sandboxed        vendor/cef (downloaded)
```

- Every web page runs in a **sandboxed** Chromium helper process.
- Each Profile gets its own isolated storage (cookies, logins, cache) under
  `~/Library/Application Support/Usun Browser/Profiles/`.
- Chromium's background services that call home are switched off, and the app opens on a
  blank page instead of contacting a website on launch.
- `docs/superpowers/` holds the design spec and the implementation plans.

## License

The code is open source under the [MIT License](LICENSE). The **Usun name and icons are not
included**. See [TRADEMARKS.md](TRADEMARKS.md).

---

<div align="center">

*Named after my daughter, Usun. Built with care, like everything that carries her name.*

**Usun Browser** · Made by GaltOchir Davaa · [galto4ir.dev](https://galto4ir.dev)

</div>
````

- [ ] **Step 2: Run the full check and commit**

Run: `make test && make smoke`
Expected: `Executed 28 tests, with 0 failures` and then `SMOKE PASS`.

```bash
git add README.md
git commit -m "docs: README with build steps and architecture"
```

---

## Done when

- `make test`: 28 core tests pass.
- `make smoke`: prints `SMOKE PASS` for both pages, which proves CEF starts, popups without a gesture are cancelled without taking over the tab, the sandboxed renderer runs JavaScript, the profile is stored on disk (not in memory) and quitting leaves no helper processes behind.
- `make run`: a Usun-styled window browses the web, and the address field resolves URLs and searches.
- All 9 manual checks in Task 8, Step 10 pass.
