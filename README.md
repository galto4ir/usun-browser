<div align="center">

<img src="icons/app-icon-512.png" width="128" alt="Usun Browser icon" />

# Usun Browser

**A calm, private browser with your Profiles in a sidebar.**

*We build the tools we wish existed.*

`macOS` · `Swift` · `Chromium (CEF)` · `English / Монгол`

</div>

---

Usun Browser is the second app in the **Usun** family, after Usun Terminal. It shares the
same design, the same Profiles idea and the same principles: no accounts, no telemetry,
no AI unless you turn it on, and your data stays on your Mac. It blocks ads and trackers by
default, with no lists downloaded behind your back.

> Status: version 0.5.0 (December 2026). Apple silicon only, not yet notarized.
> Expect rough edges, and please [report what you find](https://github.com/galto4ir/usun-browser/issues).

## Features

- **Arc-style sidebar:** address, a favorites grid, Pinned tabs with folders, then Today.
- **Profiles** with their own logins, cookies, history and theme, switched with a swipe or a click.
- **Incognito windows** (⇧⌘N): nothing about them is saved, and the last one to close ends the session.
- **Per-Profile themes:** colour, light or dark, intensity and grain, over a glass window.
- **Split view:** up to four tabs side by side (⌘D).
- A command bar (⌘T / ⌘L) over open and archived tabs, bookmarks and history.
- **History page** (⌘Y), a **Library** for downloads and media (⇧⌘J), and **Settings** (⌘,).
- **Default browser:** links from other apps open in Usun. Set it in Settings › General.
- **New version notice** at the bottom of the sidebar, from GitHub Releases. You choose when to update.
- **Screenshots** of an area, the visible page or the full page (⇧⌘2), with Copy and Save.
- **Ad and tracker blocking** by default, from lists that ship inside the app.
- **Sleeping tabs** free memory after 15 minutes. A Task Manager (⇧Esc) shows what each tab uses.
- **Automatic picture in picture** when you leave a playing video.
- **Import** from Arc (its Spaces and tabs), Chrome, Brave and Edge: bookmarks, history and logins.
- **Chrome extensions** from the Chrome Web Store, per Profile.
- **Password manager**, encrypted on your Mac, and **website notifications** and permissions.
- Plays H.264, AAC and HEVC video (Chromium built with proprietary codecs).

## Download

Get the latest **Usun-Browser-…-arm64.dmg** from [Releases](https://github.com/galto4ir/usun-browser/releases/latest). It runs on Macs with Apple silicon (M1 or later), macOS 14+.

Open the `.dmg` and drag **Usun Browser** into **Applications**. The app isn't notarized by Apple yet, so the first time macOS won't open it: go to **System Settings → Privacy & Security** and click **Open Anyway**. You only need to do this once.

## Getting started

**Requirements:** macOS 14+ on Apple Silicon, Xcode 27+. No Homebrew needed.

```bash
make run      # first run downloads the build tools and Chromium, then builds and opens the app
make test     # unit tests for the Swift core
make smoke    # end-to-end: launches the app on local pages and checks they rendered
```

`make run` builds and opens the optimized app (`build/DerivedData/Build/Products/Release/`), the one to use day to day; `make run CONFIG=Debug` opens the debug build. `make release` only builds it. `make dmg` packs the Release build into `build/Usun-Browser-<version>.dmg`, the drag-to-Applications installer (its background is designed in `icon-src/dmg/background.html`; run `icon-src/dmg/render.sh` after editing it). `make smoke` and `scripts/bench.sh` accept `CONFIG=Release`.

The first `make run` downloads pinned, checksum-verified copies of cmake, xcodegen
(`tools.lock`) and Chromium Embedded Framework (`cef.lock`) into `vendor/`. After that,
builds take seconds. The built app is at
`build/DerivedData/Build/Products/Debug/Usun Browser.app`.

Builds are signed ad hoc, so macOS asks for Keychain access again after every rebuild.
To sign with your own certificate instead (macOS then remembers "Always Allow"), create
an uncommitted `signing.local` with `USUN_SIGN_IDENTITY=<certificate SHA-1>`; list yours
with `security find-identity -v -p codesigning`.

| Command | What it does |
|---|---|
| `make tools` | Download cmake and xcodegen into `vendor/tools` |
| `make cef` | Download CEF again and rebuild its C++ wrapper library |
| `make build` | Generate the Xcode project and build the app |
| `make clean` | Remove `build/` and the generated Xcode project (keeps `vendor/`) |

## Keyboard shortcuts

| | Action | Keys |
|---|---|---|
| **Profiles** | New profile | <kbd>⌥</kbd><kbd>⌘</kbd><kbd>N</kbd> |
| | Edit current profile | <kbd>⇧</kbd><kbd>⌘</kbd><kbd>,</kbd> · Settings › Profiles |
| | Switch profile | <kbd>⌥</kbd><kbd>⌘</kbd><kbd>1</kbd>–<kbd>9</kbd> · <kbd>⌥</kbd><kbd>⌘</kbd><kbd>↑</kbd>/<kbd>↓</kbd> · two-finger swipe on the sidebar · click an icon |
| **Tabs** | New tab (command bar) | <kbd>⌘</kbd><kbd>T</kbd> |
| | Close tab | <kbd>⌘</kbd><kbd>W</kbd> · middle-click · × on hover |
| | Reopen closed tab | <kbd>⌘</kbd><kbd>⇧</kbd><kbd>T</kbd> |
| | Switch tab | <kbd>⌘</kbd><kbd>1</kbd>–<kbd>9</kbd> · <kbd>⌘</kbd><kbd>⇧</kbd><kbd>[</kbd>/<kbd>]</kbd> · <kbd>⌃</kbd><kbd>Tab</kbd> |
| | Rename tab or folder | Double-click |
| | Pin, favorite, move to folder | Right-click a tab |
| | Reorder, pin, favorite | Drag a tab (onto a folder, the line above Today, or the favorites grid) |
| **Sidebar** | Profile menu (icon, rename, theme, new folder) | Right-click the Profile label |
| **Page** | Edit address (command bar) | <kbd>⌘</kbd><kbd>L</kbd> · click the address |
| | Find in page · next / previous | <kbd>⌘</kbd><kbd>F</kbd> · <kbd>⌘</kbd><kbd>G</kbd> / <kbd>⌘</kbd><kbd>⇧</kbd><kbd>G</kbd> |
| | Bookmark page | <kbd>⌘</kbd><kbd>⇧</kbd><kbd>B</kbd> |
| | Back / Forward | <kbd>⌘</kbd><kbd>[</kbd> / <kbd>⌘</kbd><kbd>]</kbd> |
| | Reload | <kbd>⌘</kbd><kbd>R</kbd> |
| | Zoom | <kbd>⌘</kbd><kbd>=</kbd> / <kbd>⌘</kbd><kbd>-</kbd> / <kbd>⌘</kbd><kbd>0</kbd> |
| | Capture page (area, visible, full) | <kbd>⇧</kbd><kbd>⌘</kbd><kbd>2</kbd> · View › Capture Page… |
| | Inspect (DevTools, toggles) | <kbd>⌥</kbd><kbd>⌘</kbd><kbd>I</kbd> · right-click › Inspect |
| | DevTools: docked ↔ separate window | <kbd>⌥</kbd><kbd>⇧</kbd><kbd>⌘</kbd><kbd>D</kbd> · View › Developer › Dock to Right / Bottom / Left · DevTools' own ⋮ › Dock side |
| | View source (new tab) | <kbd>⌥</kbd><kbd>⌘</kbd><kbd>U</kbd> |
| **History** | Show full history (`chrome://history`) | <kbd>⌘</kbd><kbd>Y</kbd> · History › Show Full History |
| **Split view** | Split right / down | <kbd>⌘</kbd><kbd>D</kbd> / <kbd>⌘</kbd><kbd>⇧</kbd><kbd>D</kbd> · drag a sidebar tab onto a pane's edge |
| | Focus previous / next pane | <kbd>⌥</kbd><kbd>⌘</kbd><kbd>←</kbd> / <kbd>→</kbd> · click a pane |
| | Move a pane | Drag its half of the sidebar row onto a page's edge · right-click it › Move Pane |
| | Resize · equalize | Drag a divider · double-click it |
| | Arrange · separate · close | Point at the split in the sidebar: its buttons |
| | Separate tabs | View › Separate Tabs · right-click the split |
| **Command bar** | Choose · open · close | <kbd>↑</kbd>/<kbd>↓</kbd> · <kbd>Return</kbd> · <kbd>Esc</kbd> |
| **Import** | Import from another browser | File › Import from Another Browser… |
| **Windows** | Move a tab to a new window | Drag it out of the window, or the current tab onto its page · right-click › Move to New Window |
| | Settings | <kbd>⌘</kbd><kbd>,</kbd> |
| | New window | <kbd>⌘</kbd><kbd>N</kbd> |
| | New incognito window | <kbd>⇧</kbd><kbd>⌘</kbd><kbd>N</kbd> |
| | Close window | <kbd>⌘</kbd><kbd>⇧</kbd><kbd>W</kbd> |
| | Show / hide sidebar | <kbd>⌘</kbd><kbd>S</kbd> |

Today tabs you haven't looked at for 12 hours are archived automatically (find them again
in the command bar). Pinned tabs stay.

## Import

The first time you open Usun Browser, a welcome card over the window offers to bring your
old browser over: pick the browsers it found (Customize picks single Spaces or profiles),
watch each Profile come in, and start browsing. Later, File › Import from Another Browser…
opens the same card. From **Arc**, every Space
becomes a Profile with its name, icon, theme and colour, plus its favorites, pinned tabs with
folders, today tabs and site icons. From **Arc, Chrome, Brave and Edge**, each profile's
bookmarks, history, cookies (so you stay logged in) and saved passwords come too. The importer reads copies of the other browser's files and never
changes them, and nothing leaves your Mac. macOS asks once per browser for its "Safe Storage"
Keychain key, which decrypts the cookies and passwords. Quit the browser you are importing first. An import
always creates new Profiles; to add only passwords to a Profile you already have, use
Settings › Passwords. Firefox and open tabs from Chrome-family browsers come later.

## Site permissions and notifications

Click the lock in the address pill to see whether the connection is secure, delete the site's
cookies and data, and choose what the site may do. A site that wants to send notifications or
use the camera, microphone, location or clipboard asks once; Settings › Privacy lists your
answers. Notifications arrive only while the site's tab is open and loaded in Usun: push
messages to a closed tab or a closed Usun are not supported, nor is sharing the screen.

## Incognito windows

An incognito window belongs to no Profile: you are signed out everywhere and see none of your
favorites or history. All incognito windows share one session. When the last one closes, its
cookies, logins, site data and permissions are gone; its history is never recorded. Passwords,
extensions, bookmarks and notifications are off there. Files you download and screenshots you
save stay, without the address they came from. Websites, your network and your internet provider
can still see what you do.

## Chrome extensions

Click the sliders button in the address pill, then Chrome Web Store, and choose Add to Chrome: the
extension is added to the current Profile. The same menu also opens each extension's popup;
Manage extensions turns them off or removes them. Tried: Dark Reader, uBlock Origin Lite,
Bitwarden, React Developer Tools and Google Translate (their popups).

Usun's tabs are not Chrome tabs, so some things don't work: side panels, tab managers, tab
groups, an extension's keyboard shortcuts, buttons without a popup, and "only when clicked"
site access. An extension's background part finds the shown tab only once its popup was opened.

## Passwords

Click an empty login field and Usun lists the logins saved for that site; pick one to fill
it. Nothing is filled before you pick, and only on the exact site (scheme, host and port) the
login was saved for. After you log in somewhere new, Usun offers to save the password, or to
update a changed one. Settings › Passwords searches, shows, copies and deletes them (showing
and copying ask for Touch ID or your Mac's password), and imports them from Arc, Chrome,
Brave or Edge. Each Profile has its own. Passwords are encrypted on your Mac (AES-256-GCM)
with a key kept in your macOS Keychain, and are never sent anywhere.

## Built-in pages

Usun runs Chromium in CEF's lightweight mode, which has Chromium's diagnostic pages
(`chrome://version`, `chrome://gpu`, `chrome://net-internals`, `chrome://chrome-urls`,
`chrome://crash`) but not Chrome's own screens. `chrome://history` (⌘Y) is Usun's own
History page: this Profile's pages by day, newest first, with search, ✕ to forget one, and
Clear for the last hour, today or all time. Click a page to open it there, ⌘-click to open it
in a new tab. It is a real tab, so Back and Forward work and it comes back after a restart.
Usun's own settings are in **Settings** (⌘,), not in a page. General has the search engine,
the downloads folder and import. Privacy has ad and tracker blocking, the sites allowed to
show ads, and history. Performance has sleeping tabs, the Task Manager and automatic picture
in picture. Profiles lists every Profile with Edit… and New Profile…. Advanced has where
DevTools open, the built-in pages above, and the crash log.

## Crashes

Nothing is sent automatically. Each crash is written as one line to `crashes.log` in the data
folder (`~/Library/Application Support/Usun Browser/`). Help › Show Crash Log shows that file
in the Finder. A crashed page's screen has **Report this crash**, which opens a GitHub issue
in a new tab. The issue is filled in with the app and macOS versions, the site's host (never
the full address) and why the page ended. If the whole app crashed, the next launch offers
the same for it, with where it crashed from macOS's crash report (function names only, no
file paths). You read and edit the issue before sending it. Pages ended on purpose, from the
Task Manager or to save memory, are not counted as crashes.

## Making a release

Releases are built on a Mac, not on GitHub Actions: the bundled Chromium is built from source with H.264/AAC/HEVC video (`scripts/build-cef-codecs.sh`, 3–6 hours), which CI can't do.

**Quick way:** `scripts/release.sh` (next version) or `scripts/release.sh 0.2.0` does steps 1–4 below for you: it sets the version, turns `## Unreleased` into that version's changelog section, commits, pushes, runs `make publish`, and asks whether to publish the draft. With no version it releases the current one if it was never released, otherwise the next patch version.

By hand:

1. Set `MARKETING_VERSION` in `project.yml` (for example `0.2.0`).
2. In `CHANGELOG.md`, rename `## Unreleased` to `## [0.2.0] - <date>` and start a new empty `## Unreleased` above it. That section becomes the release notes.
3. Commit on `main` and push.
4. Run `make publish`. It builds the `.dmg`, tags `v0.2.0`, pushes the tag and creates a **draft** GitHub Release with the `.dmg` and `SHA256SUMS.txt`.
5. Check the draft on GitHub, then press **Publish release**.

`make publish` refuses to run off `main`, with uncommitted or unpushed changes, for a version that is already tagged, or without the codec build of Chromium.

## How it works

```
Usun Browser.app (Swift)
  UI          SwiftUI + AppKit          App/Sources/
  Core        pure Swift, tested        Packages/UsunCore/
  Engine      Objective-C++ bridge      App/Sources/Engine/
  Chromium    CEF 158, sandboxed        vendor/cef (downloaded)
```

- Every web page runs in a **sandboxed** Chromium helper process.
- Each Profile has its own isolated storage (cookies, logins, cache) under
  `~/Library/Application Support/Usun Browser/Profiles/`, and an automated test checks that
  cookies never cross profiles.
- History (kept for a year), bookmarks and archived tabs are stored per Profile in
  `app.sqlite` and searched with SQLite full-text search; History › Clear History… forgets a
  profile's history. The search engine (Google, DuckDuckGo or Brave Search) is in Settings › General.
- Ads and trackers are blocked by default, with no lists downloaded behind your back: about
  94,000 hosts from [EasyList and EasyPrivacy](https://easylist.to) ship inside the app
  with their request-type, third-party and exception rules (CC BY-SA 3.0, plus a small MIT
  list in `App/Resources/Blocklist/extra-hosts.txt`). Pages
  you open always load; a shield in the address counts what was blocked, and you can turn
  blocking off everywhere or allow ads on one site.
- Chromium's background services that call home are switched off, and the app opens on a
  blank page instead of contacting a website on launch.
- `docs/superpowers/` holds the design spec and the implementation plans.

## License

The code is open source under the [MIT License](LICENSE).
The bundled ad and tracker host list is derived from [EasyList and EasyPrivacy](https://easylist.to),
licensed [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/). The **Usun name and icons are not
included**. See [TRADEMARKS.md](TRADEMARKS.md).

---

<div align="center">

*Named after my daughter, Usun. Built with care, like everything that carries her name.*

Part of the **USUN** family. See the [brand guidelines](docs/brand/usun-brand-guidelines.md).

**Usun Browser** · Made by GaltOchir Davaa · [galto4ir.dev](https://galto4ir.dev)

</div>
