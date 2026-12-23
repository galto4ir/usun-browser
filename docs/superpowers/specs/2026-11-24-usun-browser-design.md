# Usun Browser — v1 Design

**Date:** 2026-11-24
**Status:** Draft, awaiting user review
**Author:** GaltOchir Davaa
**Platform (v1):** macOS on Apple Silicon. Linux and Windows are later phases.
**Family:** second app in the Usun family, after Usun Terminal (`/Users/galt/galt-tools/terminal`).

## 1. Goal

Usun Browser is a Chromium-based browser with a vertical sidebar of tabs, Profiles you swipe between, a command bar and split view. Its UI is native Swift on top of CEF (Chromium Embedded Framework).

It follows the USUN brand (§5) and behaves like Usun Terminal: the same sidebar tinted with the profile color, the same Profiles idea and the same shortcuts. It has its own Usun identity and does not copy another browser's branding or exact look.

A one-time importer brings over the user's existing browser life: Spaces and tabs from Arc, plus cookies (logins), bookmarks and history from Arc, Chrome-family browsers and Firefox.

## 2. Usun principles (non-negotiable, same as Usun Terminal)

- **No accounts:** nothing to sign up for.
- **No telemetry:** the app never reports usage. CEF/Chromium reporting is disabled: no crash uploads, no metrics and no Google services, with Safe Browsing off by default and no Google sign-in.
- **Data stays on the Mac:** profiles, tabs, history, bookmarks and imported data are stored only locally.
- **No AI unless turned on:** v1 has no AI features.
- **No automatic connections:** the browser never links itself to email, calendars or other services.
- **No upsells:** nothing is paid and nothing is premium.

## 3. Architecture

```
┌──────────────────────── Usun Browser.app (Swift) ─────────────────┐
│  UI layer (SwiftUI + AppKit)                                       │
│   Sidebar · Profile switcher · Command bar · Split view · Toolbar  │
│                    │  observes / calls                             │
│  Core layer (pure Swift, no UI, no CEF)                            │
│   ProfileStore · TabStore · HistoryStore · BookmarkStore ·         │
│   SessionRestore · Importer · Localization                         │
│                    │  talks to engine via Swift protocols          │
│  Engine bridge (Objective-C++)                                     │
│   BrowserEngine · BrowserTab (NSView) · ProfileContext             │
│                    │                                               │
│  CEF (C++) → Chromium, multi-process (GPU, renderer helpers)       │
└────────────────────────────────────────────────────────────────────┘
```

### 3.1 Engine bridge (Objective-C++)
- This is the only code that includes CEF headers. Swift never sees C++ types.
- `BrowserEngine` initializes and shuts down CEF and runs the CEF message loop integrated with the AppKit run loop (`external_message_pump`).
- `ProfileContext` wraps a `CefRequestContext` whose `cache_path` is the Profile's data directory.
- `BrowserTab` wraps a `CefBrowser` and provides:
  - an `NSView` for the UI to host;
  - commands: `load(url)`, `goBack()`, `goForward()`, `reload()`, `stop()`;
  - observable state: `url`, `title`, `favicon`, `isLoading`, `canGoBack`, `canGoForward`;
  - delegate callbacks for crashes, load errors, new-window requests and downloads.
- The Core layer consumes the bridge through Swift protocols (`EngineProtocol`, `TabEngineProtocol`), so Core can be tested with fakes.
- Later Linux and Windows UIs will reuse the same bridge concept with their own native wrappers.

### 3.2 Core layer (Swift)
- Pure Swift models and stores, persisted in SQLite (with FTS5 for history and tab search).
- It has no dependency on AppKit, SwiftUI or CEF.

### 3.3 UI layer
- SwiftUI for the sidebar, command bar, profile switcher, profile editor and settings.
- AppKit for windows (overlay title bar, hidden title) and for hosting the CEF `NSView`s.

### 3.4 Build and packaging
- An Xcode project linked against the prebuilt CEF macOS binary distribution (arm64): `Chromium Embedded Framework.framework` plus `libcef_dll_wrapper` built with CMake.
- A build phase assembles the required helper bundles (`Usun Browser Helper`, `(GPU)`, `(Renderer)`, `(Plugin)`, `(Alerts)`) into `Contents/Frameworks/`.
- The CEF version is pinned in one config file. Updating CEF means changing that file, running a fetch script and rebuilding.
- Bundle ID: `dev.usun.browser`, matching `dev.usun.terminal`.
- Publisher: GaltOchir Davaa. Copyright: © 2026 GaltOchir Davaa. Homepage: https://galto4ir.dev.
- **App icon** ("Neon Earth and Cratered Moon"), already generated:
  - `icon-src/original.png`: the source artwork (1254², on a white background).
  - `icon-src/make_master.py`: copied from Usun Terminal. It cuts out the icon body, places it on Apple's 824-on-1024 grid and adds the macOS drop shadow.
  - `icon-src/icon-1024.png`: the 1024×1024 RGBA production master.
  - `icons/AppIcon.icns`: all 10 macOS sizes, from 16 to 512@2x.
  - `icons/AppIcon.appiconset/`: the same sizes as an Xcode asset catalog. The Xcode project uses this.
  - `icons/app-icon-512.png`: for the About window.
  - To regenerate after changing the artwork, run `make_master.py`, then `sips` for each size, then `iconutil`. These are the same steps as Terminal's README, with `UsunBrowser.iconset` in place of `UsunTerminal.iconset`.

### 3.5 Repository and license (same as Usun Terminal)
- The code is MIT-licensed (`LICENSE`).
- `TRADEMARKS.md` states that the Usun name and icons are not covered by MIT. Its wording is adapted from Usun Terminal's, and it lists the browser's icon paths.
- The README follows Usun Terminal's structure: header, Why, Principles, Features, Shortcuts, Getting started, How it works, Roadmap, License, and the Usun family section.
- An About window shows the icon, version, author and links, like Terminal's `about.html`.

## 4. Profiles

The word **"Profile"** is used everywhere, matching Usun Terminal. The importer still says "Arc Space" when describing what it imports.

- **Every Profile is fully isolated.** It has its own `CefRequestContext` and its own cookies, local storage, IndexedDB, cache and logins. Nothing is shared between Profiles.
- Data directory: `~/Library/Application Support/Usun Browser/Profiles/<profile-id>/`.
- Each Profile has a **name, an emoji icon and a color**. The palette and defaults match Usun Terminal:
  - colors: `#f5a524 #6aa8ff #7bd88f #c79bff #ff6b6b #5ed4e6 #ff9ad5 #d9dce5`;
  - icons: `⚡ 🪐 🔥 💰 🌸 🧪 🛠 🎮 🚀 🌙 🐳 📦 🧠 🎨 🏠 💼`.
- On first launch there is one Profile, "Default" (or the imported ones).
- A new Profile starts empty and logged out of everything.
- Deleting a Profile asks for confirmation and then deletes its data directory.
- A tab always belongs to exactly one Profile. Moving a tab to another Profile reopens its URL in the target Profile, which may not be logged in.
- **Not shared with Usun Terminal in v1.** Each app keeps its own profile list. A shared profile file (`~/Library/Application Support/Usun/profiles.json`) is a possible later phase and would need changes to Terminal too.

## 5. Visual design (USUN brand)

The look follows the **USUN Brand Identity Guidelines v1.0** (`docs/brand/usun-brand-guidelines.md`), which replace the earlier "match Usun Terminal's palette" rule. Usun Terminal is expected to move to the same brand.

- Palette (brand §03):

  | Token | Value | Brand name / use |
  |---|---|---|
  | background | `#050816` | Deep Space: window background |
  | panel | `#0B1230` | Midnight Navy: sidebar and surfaces |
  | border | `#1C2547` | a navy line between the two |
  | foreground | `#FFFFFF` | Pure White: primary text |
  | muted | `#A1A9BC` | Silver Gray: secondary text |
  | dim | `#5B6380` | disabled controls |
  | red | `#ff6b6b` | errors |
  | accent | `#00C2FF` | Astral Blue: highlights |
  | signature gradient | `#00C2FF → #6366FF → #8B5CF6` | only for selection, primary buttons and small accents |

- Balance: about 65% Deep Space / Navy, 25% white and gray, 10% blue and violet. Gradients stay rare.
- **Themes per Profile:** each Profile has its own theme, as in Arc: a colour, light or dark content, an intensity and a grain. The window frame and sidebar are vibrancy (the desktop blurred through the window) under the theme colour and its grain; the page stays in an opaque rounded card. Text always keeps at least 4.5:1 contrast. The USUN palette above is the default for new Profiles. Existing Profiles get a dark theme at 25% intensity, close to the old navy look. The window's appearance follows the shown Profile. The command bar and the Profile and import sheets keep their dark style. The About window follows the system appearance, as Usun Terminal's does.
- **Type (brand §04):** Inter for all interface text (13 pt base; Medium for labels), and Sora for headings (SemiBold). Both are bundled in the app under the SIL Open Font License. SF Symbols stay the system font.
- **Profile colors:** a brand-first palette of 8: Astral Blue `#00c2ff`, Cosmic Violet `#6366ff`, Nebula Purple `#8b5cf6`, then muted companions to tell profiles apart: teal `#2dd4bf`, green `#4ade80`, amber `#f5a524`, rose `#fb7185` and silver `#a1a9bc`. The first profile is Astral Blue. Profile emoji icons stay as in Usun Terminal.
- Sidebar:
  - 240 pt wide.
  - The background is the Profile's theme (vibrancy, theme colour at 88% and grain). The colour blends toward the next Profile when switching.
  - The selected tab gets a thin bar in the signature gradient.
- Overlay title bar with a hidden title. The traffic lights sit over the top of the sidebar, as in Terminal.

## 6. UI features (v1)

### 6.1 Window layout
- The left sidebar holds, from top to bottom:
  - the title-bar area;
  - navigation (back, forward, reload) and the address pill;
  - the **favorites grid** (four rounded tiles to a row);
  - a small **Profile label row** (icon and name);
  - **Pinned** tabs and folders;
  - a divider with Clear;
  - "+ New Tab";
  - **Today** tabs;
  - the **Profile icons row** at the bottom.
- Web content fills the rest of the window.
- **⌘S** toggles the sidebar. When the sidebar is hidden, hovering at the left edge slides it out temporarily.

### 6.2 Sidebar tabs
- **Pinned:** these persist until unpinned.
- **Today:** these are auto-archived after 12 hours of inactivity (configurable in Settings). Archived tabs are kept in the database and can be searched from the command bar.
- **Favorites:** tabs shown as tiles at the top. A click selects the tab. Add or remove one from a tab's or tile's menu, or drag a tab onto the grid (and a tile out to Pinned or Today).
- **Folders:** Pinned holds nested folders. A folder row opens and closes with a click (saved), children are indented, and an open empty folder shows "Empty". Create with New Folder (top of Pinned or inside a folder), rename by double-click, delete from the menu (it asks first when the folder holds tabs, then closes them). Drag a tab or folder onto a folder row to move it inside, or between rows to place it. Folders stay in Pinned and can't go into themselves.
- Tabs can be dragged to reorder or moved between favorites, Pinned (with its folders) and Today.
- **⌘1–9** go through favorites, then Pinned depth-first, then Today.
- Tabs that haven't loaded show the site icon cached per Profile.
- Middle-click or **⌘W** closes a tab. Double-clicking a tab renames it, as in Terminal.

### 6.3 Profiles in the UI
- Switch Profiles by clicking a Profile icon, pressing **⌥⌘1–9** or **⌥⌘↑/↓**, or swiping left or right with two fingers on the sidebar. The tab list slides to the new Profile, as in Terminal.
- Each Profile keeps its own tab list and remembers its selected tab.
- Tabs in other Profiles keep running in the background, as Terminal sessions do.
- Right-click the Profile label row (or the sidebar's empty area, or a Profile icon) for the **Profile menu**: Change Profile Icon… (Emoji | Icon), Rename Profile…, Edit Theme Color…, New Folder, Edit Profile… and Delete Profile…. The icon can be an emoji, one of 64 symbols, or the name's first letter. The theme editor changes colour, Light | Dark, intensity and grain live.
- **⌘⇧N** creates a new Profile. **⌘,** edits the current Profile's name, icon and color, or deletes it.

### 6.4 Command bar
- A floating centered panel. **⌘T** opens it in "new tab" mode and **⌘L** opens it in "edit current URL" mode.
- Results are ranked in this order:
  1. open tabs in the current Profile;
  2. open tabs in other Profiles;
  3. archived tabs;
  4. bookmarks;
  5. history;
  6. "Go to URL" or "Search the web".
- Commands: New Profile, Toggle sidebar, Copy URL, Split right, Split down, Archive tab.
- The default search engine is Google. Settings also offers DuckDuckGo and Brave Search.
- Keyboard: ↑/↓ choose, Enter opens, Esc closes.

### 6.5 Split view
Detailed design: `2026-12-15-usun-browser-split-view-design.md` (nested tree, saved, favorites excluded; DevTools Toggle Dock moves to ⌥⇧⌘D).
- 2 to 4 tabs in one view.
- **⌘D** splits right and **⌘⇧D** splits down, the same keys as Terminal. The new pane opens the command bar so you can pick a tab or URL.
- Tabs can also be dragged onto the edge of the content area.
- **⌥⌘← / ⌥⌘→** move focus between panes. ⌘[ and ⌘] are kept for Back and Forward, as in every browser.
- Dividers can be resized. The split shows as one grouped item in the sidebar, and closing the split returns the tabs to separate tabs.
- All tabs in a split must belong to the same Profile.

### 6.6 Other shortcuts (from Terminal and browser conventions)

| Action | Keys |
|---|---|
| New window | ⌘N |
| Close window | ⌘⇧W |
| Switch tab | ⌘1–9, ⌘⇧[ / ⌘⇧], ⌃Tab |
| Back / Forward | ⌘[ / ⌘], or a two-finger swipe on the page |
| Reload | ⌘R |
| Find in page | ⌘F |
| Zoom | ⌘+ / ⌘− / ⌘0 |
| Reopen closed tab | ⌘⇧T |
| Split right / down | ⌘D / ⌘⇧D |
| Focus previous / next pane | ⌥⌘← / ⌥⌘→ |

Note: the two-finger swipe on the **page** is Back/Forward, and the two-finger swipe on the **sidebar** switches Profile.

### 6.7 Language
- English and Монгол, with an **EN / МН** switch. A Mac set to Mongolian starts in Mongolian, as in Terminal.
- All UI strings live in one localization table, and import messages and error pages are translated too.

### 6.8 Ad and tracker blocking
- On by default, for every Profile. A sub-resource request to a listed host (or any of its subdomains) is cancelled before it is sent, if the host's rule covers it.
- The list is bundled with the app and never downloaded. It holds about 94,000 hosts taken from EasyList and EasyPrivacy, keeping their semantics:
  - only rules that name a whole host (`||host^`) with no options, or options that name just request types and third-party (not `$domain=`, negations, `popup`, `document` or `redirect`);
  - **request-type limits:** a rule like `soundcloud.com $ping` blocks only pings to that host, so the site itself still works;
  - **third-party limits:** a rule like `sentry.io $third-party` blocks the host only on other sites' pages, never on its own site or its subdomains;
  - **exceptions:** EasyList's host exceptions (`@@||host…` without `$domain=`) are never blocked, nor are their subdomains;
  - `App/Resources/Blocklist/extra-hosts.txt` (MIT) adds four large Google ad hosts that EasyList blocks only by path, with no limits.
- The list is read and parsed off the main thread at launch; requests that start while it loads wait for it (about 100 ms), so launch isn't slowed and the first page is still blocked.
- Main-frame navigations are never blocked, so a page you open always loads. WebSockets aren't blocked either: CEF 158 doesn't pass their handshakes to the request handler.
- A shield in the address shows how many requests were blocked on the current page (since its address last changed).
- It can be turned off everywhere (app menu › Block Ads and Trackers) or allowed for one site (Bookmarks › Allow Ads on the site, or the command bar command). A change applies to every tab's next request; the selected tab reloads so it shows at once.
- EasyList and EasyPrivacy are licensed CC BY-SA 3.0; the combined list is distributed under CC BY-SA 3.0, and the app credits them in the README and keeps the licence with the list.

## 7. Import from other browsers

A one-time copy with no ongoing sync. It is offered on a first-launch screen and is also available from Settings → Import.

The importer ships in two parts. **5A** (done): Arc, Chrome, Brave and Edge, with Spaces/profiles, tabs (Arc only), bookmarks, history and cookies, from File › Import from Another Browser…. **5B** (next): Firefox, open tabs for the Chrome family and the first-launch import screen.

| Data | Arc | Chrome-family (Chrome, Brave, Edge) | Firefox |
|---|---|---|---|
| Spaces, pinned tabs, folders | ✅ | — | — |
| Open tabs / session | ✅ | ✅ | ✅ |
| Bookmarks | ✅ | ✅ | ✅ |
| History | ✅ | ✅ | ✅ |
| Cookies (logins) | ✅ | ✅ | ✅ |
| Saved passwords | count only | count only | count only |

Safari and extensions are out of scope for v1.

### 7.1 Mapping
- **Arc:** each Arc Space becomes one Usun Profile, with the same name, favorites, pinned tabs, today tabs and nested folders. Folders, favorites, the theme (colour, light or dark, intensity, grain), named icons and each tab's cached site icon are kept.
  - The Profile's icon and color come from the Arc Space where possible. Otherwise the next one from the Usun palette is used.
  - Cookies, history and bookmarks come from the Arc profile that Space used. If two Arc Spaces share one Arc profile, the cookies are copied into both Usun Profiles.
- **Chrome-family:** each browser profile becomes a Usun Profile named "<Browser> – <Profile name>".
- **Firefox:** each Firefox profile becomes a Usun Profile named "Firefox – <Profile name>".

### 7.2 Mechanics
- Modules: `Importer` in Core, with `ArcReader`, `ChromiumReader` (shared by Arc, Chrome, Brave and Edge) and `FirefoxReader`.
- The source browser must not be running. The importer detects it and asks the user to quit it.
- Source SQLite files are copied to a temporary directory before reading and are never opened in place.
- **Chromium cookie decryption:**
  - Read the "<Browser> Safe Storage" password from the Keychain. macOS shows its one-time access prompt, which the user approves.
  - Derive the key with PBKDF2 and decrypt the `v10` values with AES-128-CBC.
  - Handle the 32-byte domain-hash prefix used by newer cookie DB versions.
- **Firefox cookies** are plaintext in `cookies.sqlite`. Session tabs come from `sessionstore.jsonlz4` (mozlz4).
- **Writing cookies:** decrypted cookies are written into the target Profile through the CEF cookie manager (`CefCookieManager::SetCookie`) after that Profile's request context is created. They are never written straight into CEF's files.
- **Passwords:**
  - Not imported in v1. The importer reports how many it found.
  - It suggests exporting them to a password manager (1Password, Bitwarden, or the macOS Passwords app).
  - A built-in password manager is planned for phase 2.
- **Privacy:** decrypted secrets exist only in memory during the import and are never logged. Nothing leaves the machine.

### 7.3 Known limitations (shown to the user)
- Some sites (for example Google and banks) may require signing in again despite imported cookies.
- Firefox profiles protected by a primary password are skipped for cookies and passwords. Bookmarks and history are still imported.

## 8. Data and session restore

`~/Library/Application Support/Usun Browser/` contains:
- `app.sqlite`: Profiles, tabs (pinned, today and archived), split groups, bookmarks, history (with FTS5 search) and settings.
- `Profiles/<profile-id>/`: the CEF data for each Profile.

Session restore:
- State is saved on each change (debounced by about 1 second) and again when the app quits.
- On launch, all Profiles, tabs, splits and the window frame are restored.
- Only the selected tab of each Profile loads its page right away. Other tabs load when first selected.
- Extra windows (⌘N) start with the current Profile and a new tab. They share the Profile list and, in each Profile, Favorites, Pinned and folders (`SidebarSync`); Today is each window's own and only the main window's is saved.

## 9. Error handling

| Failure | Behavior |
|---|---|
| Renderer crash | That tab shows a "This page crashed — Reload" panel. Other tabs keep running. |
| GPU process crash | CEF relaunches it automatically, and the event is logged locally. |
| Load error (network, DNS) | A built-in Usun-styled error page with a Retry button. |
| Certificate error | An error page. There is no one-click bypass in v1. |
| `app.sqlite` corrupt at launch | Rename it to `app.sqlite.bak`, start fresh and show a warning. Never refuse to launch. |
| Import fails partway | Each data type imports in its own transaction, and a summary screen lists what was imported, skipped or failed, and why. |

## 10. Testing

- **Core:** XCTest unit tests for Profiles, tabs, archive rules, command bar ranking and session restore, using fake engines.
- **Importers:** fixture-based tests with small sample Arc sidebar JSON, Chromium `Bookmarks` / `History` / `Cookies` (including an encrypted cookie with a known test key), and Firefox `places.sqlite` / `cookies.sqlite` / `sessionstore.jsonlz4`.
- **Engine bridge:** integration tests that start CEF, load a local HTML page and check navigation and title events and Profile isolation (a cookie set in Profile A is not visible in Profile B).
- **Stress test (like Usun Terminal):**
  - Running with `USUN_STRESS=1 USUN_STRESS_OUT=<path>` uses a throwaway Profile. It:
    1. opens 30 tabs of local test pages;
    2. switches between them rapidly;
    3. builds 5 splits of 4 tabs;
    4. opens and closes tabs in bursts;
    5. switches Profiles repeatedly.
  - It writes a JSON report with each step's duration and `maxFrameGapMs`, and checks that no tab processes leak.
  - It never touches saved data.
- **UI:** a manual smoke checklist covering Profile creation, tabs, split view, the command bar, EN/МН switching, quit and relaunch, and import. XCUITest comes later.

## 11. Out of scope for v1

- Extensions
- The built-in password manager
- Sync
- Sharing profiles with Usun Terminal
- Linux and Windows builds
- Auto-update
- Code signing and notarization for distribution
- Safari import
- Intel (x86_64) builds
- Any AI features

## 12. Future phases (not designed here)

- **Phase 2:** password manager (Keychain-backed, autofill, save prompts, password import), tab folders, Intel builds, signing and notarization.
- **Phase 3:** Linux and Windows UIs on the same engine-bridge concept, profiles shared with Usun Terminal, and limited extension support.
