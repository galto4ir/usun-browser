# Changelog

All notable changes to Usun Browser. Newest first. Each plan lands on `main` as one merge.

## Unreleased

## [0.6.0] - 2026-12-27

Find in page, and tabs that move to their own window.

**New**
- Find in Page (⌘F): a bar at the page's top right with the number of matches. Return or ⌘G goes
  to the next one, ⇧⌘G to the previous one, Esc closes it. Each tab keeps its own search.
- Drag a tab out of the window, or drop the current tab on its own page, to give it a window
  of its own, as in Arc. The page moves as it is, without loading again. Also "Move to New Window" in the tab's menu and the Tab menu.
  Favorites and pinned tabs stay in both windows.
- Move a pane of a split: drag its half of the split's row onto the left, right, top or bottom
  edge of a page, or right-click it › Move Pane.
- A split in the sidebar is a card, as in Usun Terminal. Point at it for Side by Side, Stacked,
  Grid (3 or 4 panes), Separate Tabs and Close Split; each pane has its own ×.
- Quitting puts Today tabs you moved out back in the main window.

**Fixed**
- Dragging a sidebar tab onto the left, right, top or bottom edge of a page makes a split
  again: macOS refused every such drop.

**Known limits**
- Find in Page may not scroll fully to a match inside a frame from another website.
- A whole split or a folder can't be dragged out to a new window yet.
- The app is not notarized yet: the first launch needs System Settings › Privacy & Security
  › Open Anyway.
- Apple silicon only.

## Development notes for 0.6.0

- `make smoke`: `tab-to-window` and `find` scenarios; played drags now allow only what real ones do.

## [0.5.0] - 2026-12-24

Incognito windows.

**New**
- New Incognito Window (⇧⌘N, File menu or command bar): a dark window that belongs to no
  Profile. Its cookies, logins, site data and permissions stay in memory and are gone when the
  last incognito window closes. History is never recorded.
- Passwords, extensions, bookmarks and notifications are off there. Downloads and screenshots
  are kept, without the "Where from" address. A page crash is logged without its site.
- Links from other apps still open in a normal window.

**Changed**
- New Profile is now ⌥⌘N; ⇧⌘N opens an incognito window.

**Known limits**
- Extensions can't be allowed in incognito yet.
- The app is not notarized yet: the first launch needs System Settings › Privacy & Security
  › Open Anyway.
- Apple silicon only.

## Development notes for 0.5.0

**Development**
- `make smoke`: an `incognito` scenario, which searches the whole data folder for traces.

## [0.4.2] - 2026-12-23

Actions for your latest downloads.

**New**
- The list above the Library button has actions. Point at a file for Copy, Show in Finder and
  Move to Trash, or right-click it. A running download can be paused, a failed one retried.

**Known limits**
- The app is not notarized yet: the first launch needs System Settings › Privacy & Security
  › Open Anyway.
- Apple silicon only.

## Development notes for 0.4.2

**Development**
- `make smoke`: a `download-list` scenario.

## [0.4.1] - 2026-12-23

Links that open other apps.

**Fixed**
- Links that belong to another app (the App Store, Zoom, Teams, Spotify…) showed "This site
  can't be reached". Usun now asks, for example "Open App Store?", and the page stays.

**New**
- "Always allow" in that question, per site and link type. Take it back in the site panel (the
  lock) or in Settings › Privacy.
- App links also work typed in the search field and from bookmarks, without an empty tab.
- Email links open your mail app at once.

**Better**
- As in Chrome, a site can ask to open an app only once until you click or type again, and
  risky link types (files, scripts, network drives) are never opened from a page.

**Known limits**
- Websites can't register themselves for link types yet (Gmail for email links, for example).
- The app is not notarized yet: the first launch needs System Settings › Privacy & Security
  › Open Anyway.
- Apple silicon only.

## Development notes for 0.4.1

**Development**
- `make smoke`: an `external-link` scenario.

## [0.4.0] - 2026-12-23

Your links in every window, and a search that finishes your words.

**New**
- New windows (⌘N) show your favorites, pinned links and folders. They are the same in every
  window: add, rename, move or remove one and all windows follow, and it is saved, also while
  the main window is closed. Each window keeps its own Today tabs and its own page in a link.
- The search field fills in the best match as you type, like Spotlight: "git" becomes
  "github.com — Open". Return opens it, Delete takes the filled-in part away, → or Tab keeps
  it. On the start page and in the command bar (⌘T, ⌘L).
- The start page's search also finds your open tabs, pinned links and bookmarks.
- Right-click in a page, as in Chrome: open a link in a new tab, a new window or split view,
  download it or copy its address; open, save or copy an image; search the web for the
  selected text; Reload and Print.

**Better**
- A link removed in one window never closes its page in another: it moves to Today there.

**Known limits**
- Today tabs of extra windows are still not restored after quitting.
- The app is not notarized yet: the first launch needs System Settings › Privacy & Security
  › Open Anyway.
- Apple silicon only.

## Development notes for 0.4.0

**Development**
- `make smoke`: `new-window`, `search-field` and `page-menu` scenarios. Runs no longer change
  the window size the installed app remembers.

## [0.3.3] - 2026-12-22

Downloads you can cancel.

**Fixed**
- Cancelling a download left it stuck in the list. It now goes away at once.
- Closing a tab while it was downloading left a stuck download too. It now says Failed, with a
  Retry button.
- A tab that is downloading no longer goes to sleep, which stopped its download.

**Better**
- The small list above the Library button has a ✕ to cancel or remove a download.

**Known limits**
- Closing a tab still stops its downloads.
- The app is not notarized yet: the first launch needs System Settings › Privacy & Security
  › Open Anyway.
- Apple silicon only.

## Development notes for 0.3.3

**Fixed**
- Cancelling a download left it stuck in the list, and counted as running on quit: Chromium
  reports a cancelled download without its path, and Usun skipped such reports.
- Closing a tab stops its downloads, but they stayed in the list as if running. They now read
  Failed, with Retry.
- A tab with a running download no longer goes to sleep, which stopped the download.

**Better**
- The list over the Library button has a ✕ to cancel a running download or remove a failed one.

**Development**
- `make smoke`: a `download-cancel` scenario, with a slow local server (scripts/slow-download.py).

## [0.3.2] - 2026-12-22

Full-page screenshots that show the whole page.

**Fixed**
- Full Page left empty areas on sites that fade sections in, or load pictures, as you scroll.
  Usun now scrolls through the page first and waits for them, then takes the picture and goes
  back to where you were. It takes a few seconds longer.

**Better**
- The full-page preview has a blue border, and the page behind it is almost hidden, so you see
  clearly what you are about to copy or save.

**Known limits**
- Sites that hide sections again after you scroll past them can still have empty areas. Endless
  feeds are captured as far as they load in about 20 seconds, and extremely long pages are cut
  off.
- The app is not notarized yet: the first launch needs System Settings › Privacy & Security
  › Open Anyway.
- Apple silicon only.

## Development notes for 0.3.2

**Fixed**
- Full-page screenshots had empty areas on sites that fade parts in, or load pictures, as you
  scroll. Usun now scrolls through the page first, unseen, and waits for images and animations.
  It takes a few seconds longer; an endless feed is scrolled for 20 seconds at most.


**Better**
- The full-page preview has a blue border, and the page behind it is almost hidden, so it is
  clear what the picture is.

**Development**
- `USUN_SNAPSHOT_REVEAL=full-page` saves the full-page screenshot of the shown page, and the
  window with its preview.

## [0.3.1] - 2026-12-22

Better screenshots.

**Better**
- **Two buttons for screenshots:** click the sliders button at the end of the address box (it was
  a puzzle piece), then Capture Area or Full Page. Your extensions are in the same menu.
- **Copy and Save buttons:** the area you draw stays on screen, so you can draw it again, copy it
  (⌘C) or save it to Downloads. A full page shows a preview first. Nothing is copied or saved
  until you choose.

**Fixed**
- Full Page gave no picture on sites that change their address while you scroll.

**Known limits**
- Full-page screenshots: pictures a site loads only while you scroll can be blank, and extremely
  long pages are cut off.
- The app is not notarized yet: the first launch needs System Settings › Privacy & Security
  › Open Anyway.
- Apple silicon only.

## Development notes for 0.3.1

**Changed**
- Screenshots work as in Arc. The button at the end of the address box has Capture Area and Full
  Page above the extensions (it was a puzzle piece). A drawn area stays, to draw again or to
  Copy (⌘C, Return) or Save; a full page shows a preview with the same choices. Nothing is
  copied or saved until you choose. View › Capture Full Page.

**Fixed**
- A full-page screenshot cancelled itself on sites that change the address while scrolling.

## [0.3.0] - 2026-12-22

Screenshots, Usun as your default browser, and a notice when a new version is out.

**New**
- **Screenshots:** press ⇧⌘2 and drag an area, or choose Visible Page or Full Page. The picture
  is copied and saved to Downloads.
- **Default browser:** links you click in other apps can open in Usun. It asks once you've used
  it a little, or set it in Settings › General.
- **New version card:** from this version on, Usun tells you at the bottom of the sidebar when a
  new one is out. It asks GitHub at launch and once a day, and you download it yourself.
  Settings › General turns it off.

**Better**
- Double-click the strip above the page to make the window bigger, and again to put it back.
- Full screen: the sidebar button sits at the left edge, without an empty gap.

**Known limits**
- Full-page screenshots: pictures a site loads only while you scroll can be blank, and extremely
  long pages are cut off.
- The app is not notarized yet: the first launch needs System Settings › Privacy & Security
  › Open Anyway.
- Apple silicon only.

## Development notes for 0.3.0

**Added**
- Usun can be the Mac's default browser: links clicked in other apps, and .html files, open
  in a new tab of the front window. Usun asks in the window's corner on its second launch,
  and once more two weeks later at most. Settings › General has a button and shows the state.
- New version card at the bottom of the sidebar. Download opens its page, ✕ hides it
  until the next version. Usun asks GitHub at launch and once a day; Settings › General ›
  Updates turns that off or checks now. Nothing is downloaded or installed by itself.
- `make smoke`: `default-browser` and `update-notice` scenarios.
- Screenshots: ⇧⌘2 (View › Capture Page…) freezes the page. Drag an area, or choose Visible
  Page or Full Page. The PNG is copied and saved to Downloads, and a thumbnail in the corner
  opens it, drags it into another app or shows it in Finder. In a split it captures the
  focused pane. No Screen Recording permission is needed.
- `make smoke`: a `screenshot` scenario.
- `USUN_PREVIEW_UPDATE=99.0.0` shows the new version notice, to look at it.

**Fixed**
- A double-click on the strip above the page resizes the window and puts it back, as on the
  sidebar's top row.
- Full screen: the sidebar button moves to the left edge, with no gap for the window buttons.

**Known limits**
- Full page: images a site loads only while scrolling can be blank, and a page longer than
  100 megapixels at 1x is cut off (the thumbnail says so).

## [0.2.0] - 2026-12-22

Chrome extensions, a password manager, website notifications and a faster sidebar.

**New**
- **Chrome extensions:** click the puzzle piece in the address box, open the Chrome Web Store
  (a normal tab) and choose Add to Chrome. Each Profile has its own. Popups open from the
  puzzle piece.
- **Password manager:** fills saved logins when you pick one, offers to save new ones, and
  imports them from Arc, Chrome, Brave and Edge. Encrypted on your Mac, with the key in your
  Keychain. Settings › Passwords.
- **Website notifications** as macOS notifications. A click opens the tab that sent it.
- **Camera, microphone, location and clipboard:** sites ask once, and you Allow or Block.
- **Site panel:** click the lock beside the address for the connection, cookies and what the
  site may do. Settings › Privacy lists every site you decided on.

**Better**
- Folders open and close the moment you click them.
- Dragging tabs and folders: they land where the marker shows, and the blue line no longer
  stays behind.
- Folders are one level deep. A folder inside another moves out beside it, with its tabs.
- DevTools close with their ✕, ⌥⌘I and the window's red button.

**Before you update**
- This version upgrades Usun's data, and 0.1.0 can't open it afterwards. To be able to go
  back, copy `~/Library/Application Support/Usun Browser` first.

**Known limits**
- Some extensions work only partly: side panels, tab managers, extension keyboard shortcuts
  and buttons without a popup don't work.
- Notifications arrive only while the site's tab is open and loaded. Screen sharing isn't
  supported yet.
- The app is not notarized yet: the first launch needs System Settings › Privacy & Security
  › Open Anyway.
- Apple silicon only.

## Development notes for 0.2.0

**Added**
- Chrome extensions, per Profile. The real Chrome Web Store opens as a tab and its "Add to
  Chrome" works there. Manage Extensions turns them off, removes and updates them: a plain
  window without Chrome's tabs and address bar, as chrome://extensions stays blank in a tab.
- Chrome makes a browser window of its own after an install, for the extension's welcome
  page. It never shows: its page opens as a Usun tab.
- The puzzle piece in the address pill lists the Profile's extensions and opens their popups.
  Chromium doesn't tell extensions which Usun tab is shown, so Usun does, in their pages and,
  once a popup has been opened, in their service worker.
- Settings › Extensions.
- Website notifications: a site asks once, then its notifications show as macOS ones. A click
  opens the tab that sent it, in its Profile. A tab whose site may notify doesn't go to sleep.
- Camera, microphone, location and clipboard: sites can ask for them (before, requests were
  refused or never answered). Allow or Block is remembered per Profile and exact site.
- Site panel, behind the lock in the address pill: is the connection secure, the site's
  cookies and data (with Delete Data), and what the site may do.
- Settings › Privacy › Site permissions: every site you allowed or blocked, to change or reset.
- Database schema v8: an older Usun can't open it afterwards.
- Password manager. Click an empty login field to pick a login saved for that site; nothing
  fills before that, and only on the exact site it was saved for (checked in the app and
  again in the page's process).
- "Save password?" after a login, "Update password?" when it changed, and Never for a site.
  Works for sign-ins in two steps and pages that log in without loading a new page.
- Settings › Passwords: search, show, copy (Touch ID or the Mac's password), delete, turn the
  offers off, sites never saved. A copied password leaves the clipboard after a minute.
- Passwords are imported from Arc, Chrome, Brave and Edge, with a new Profile or (Settings ›
  Passwords) into one you already have. Logins already saved there stay as they are.
- Encrypted with AES-256-GCM, per Profile; the key is in the macOS Keychain. Database schema
  v7: an older Usun can't open it afterwards.
- The drop marker also shows for Favorites, the end of Pinned, and the top and end of Today.

**Changed**
- Folders are one level deep: a folder holds tabs, never another folder ("New Folder Inside"
  is gone). A folder inside another moves out, right after the one it was in, with its name
  and tabs; so do nested folders imported from Arc.

**Fixed**
- The blue drop marker could stay in the sidebar after a drag had ended. It now goes when the
  mouse button comes up, and only shows where a drop would change something.
- Folders open and close as soon as they are clicked: every click waited some 360 ms to see
  whether a second one followed. A double-click still renames.
- A tab dropped while a folder was opening could land beside where the marker was.
- A tab dropped next to the selected tab of a closed folder vanished into it: the folder opens.
- Pin Tab puts the tab at the end of Pinned, also with several folders there.
- The import counted sites marked "never save" as saved passwords.
- DevTools close again: their own ✕, ⌥⌘I and the red button of their separate window did
  nothing before (only closing the tab closed them). Smoke run `devtools-close` checks all three.

**Tests**
- 473 unit tests. New smoke run `extensions` (listed, popup and worker find the shown tab,
  options page, manage window, Chrome's own window kept away). New smoke run `permissions` (ask, notify, click, stay awake, block, camera,
  delete site data). New smoke run `passwords` (save, fill, refused on another site, update);
  `import` checks decrypted passwords.
- `SidebarStressTests`: some 9,600 random moves, folder and split changes checked against a
  plain model, saving and loading included. New smoke run `sidebar-drag`: 120 random drags
  over the real sidebar.
- `download` no longer fails now and then: its page started a download in its first moments.

## [0.1.0] - 2026-12-21

The first public release of Usun Browser: an Arc-style browser for macOS, built on
Chromium (CEF 158) and Swift. Apple silicon, macOS 14 or later.

**What's in it**
- **Sidebar:** the address, a favorites grid, Pinned tabs with nested folders, then Today.
  Drag to reorder, pin, favorite or file into folders. Cleared tabs stay searchable.
- **Profiles:** each has its own logins, cookies, history and theme (colour, light or dark,
  glass, grain). Switch with a two-finger swipe on the sidebar, a click or ⌥⌘1–9.
- **Split view:** up to four tabs side by side (⌘D, ⇧⌘D, or drag a tab onto a page's edge).
- **Closing tabs:** a pinned tab closes in two steps, as in Arc. "—" unloads it, then "×"
  removes it from the sidebar. ⌘Z right after a close brings the tab back.
- **Command bar** (⌘T / ⌘L): open and archived tabs, bookmarks and history in one search.
- **Start page** for new tabs, with search and the sites you visit most.
- **History** (⌘Y or `chrome://history`), grouped by day, with search and clearing.
- **Library** (⇧⌘J) for downloads and media. Downloads save to ~/Downloads without a dialog.
- **Settings** (⌘,) for the search engine, blocking, sleeping tabs, picture in picture,
  Profiles and DevTools.
- **Ad and tracker blocking** on by default, from EasyList and EasyPrivacy shipped in the
  app. Nothing is downloaded behind your back.
- **Memory:** tabs sleep after 15 minutes. A memory meter sits in the sidebar, and the Task
  Manager (⇧Esc) shows each tab.
- **Automatic picture in picture** when you leave a playing video.
- **Import** from Arc (its Spaces and tabs), Chrome, Brave and Microsoft Edge: bookmarks,
  history and logins.
- **Video:** H.264, AAC and HEVC play (Chromium is built with proprietary codecs).
- **Crashes** are logged on your Mac. "Report this crash" opens a pre-filled GitHub issue.
  Nothing is sent on its own.

No accounts, no telemetry, and your data stays on your Mac.

**Known limits**
- The app is not notarized yet: the first launch needs System Settings › Privacy & Security
  › Open Anyway.
- Apple silicon only. Chrome extensions aren't supported.

## Development history (before 0.1.0)

### 2026-12-21 (Tab closing, smooth resizing, steady site icons)

**Added**
- ⌘Z right after closing a tab takes the close back. A tab that left the sidebar returns
  to the same place (section, folder and position) and is selected again. An unloaded
  pinned tab or favorite loads again. Once you press any other key, ⌘Z goes back to the
  page or text field.

**Changed**
- Pinned tabs close in two steps, as in Arc. On a loaded pinned tab the row button is
  "—": it unloads the tab, which ends its process and keeps it in the sidebar. Once the
  tab is unloaded the button is "×", which removes it from the sidebar. ⌘W works the same
  way. Today tabs still close in one step.
- Resizing is smooth. Window resizing and sidebar-edge dragging no longer stutter (new
  `bench-resize`, `BENCH_ONLY=resize scripts/bench.sh`). Before, about two-thirds of
  frames during a window resize took over 25 ms; now none do. A sidebar drag with four
  Profiles went from about 270 slow frames to about 20. Fixes:
  - The Start page, History page and crash panel are kept, hidden, in every pane. While
    hidden they no longer follow the pane's size. Before, SwiftUI laid each one out again
    at every step, and the CPU redrew the Start page's background.
  - The Start page background is rendered on the GPU (`drawingGroup`).
  - The sidebar's width is applied in the same pass as the drag step, instead of on the
    next run-loop turn. That turn laid the window out twice per step.
  - The Profile bar is no longer rebuilt at each step of a sidebar drag.
  - Hidden Profiles' sidebars keep their width and place while the edge is dragged, and
    lay out once when the drag ends.
- A tab's site icon stays visible while the page loads or reloads. It's no longer
  swapped for a spinner each time. The spinner appears only for a page that has no icon
  yet, either live or saved. The reload button still turns into Stop while the page
  loads.

### 2026-12-21 (Settings)

**Added**
- A Settings window (Usun Browser › Settings…, ⌘,) in the brand's deep-space look. It
  has a column of sections:
  - **General**: search engine, where downloads are saved (Show in Finder), and Import….
  - **Privacy**: block ads and trackers, with every site allowed to show ads listed and a
    Block Again button for each. Also Show History and Clear History….
  - **Performance**: sleep tabs after, the Task Manager, and automatic picture in picture.
  - **Profiles**: every Profile with its icon and Edit…, plus New Profile….
  - **Advanced**: where DevTools open, the built-in `chrome://` pages
    (history, version, gpu, net-internals, chrome-urls) with Open buttons, and the crash log.

**Changed**
- Edit Profile… moved from ⌘, to ⇧⌘,. ⌘, is Settings, as in every Mac app.
- The app menu's Search Engine, Block Ads and Trackers, Automatic Picture in Picture and
  Sleep Tabs After items moved into Settings.

### 2026-12-21 (Faster Library and folders)

**Changed**
- Opening and closing a folder in the sidebar is quick (a short ease instead of the
  long spring) and keeps 120 frames a second. With one Profile, every frame took
  about 8 ms in `scripts/bench.sh` (it took up to 30 ms before).
- Opening and closing the Library is smoother. The page slides on the GPU and resizes
  once instead of on every frame. The Library is drawn in its own view, so the tabs
  under it no longer lay themselves out again at its width. Its worst frame went from
  83 to 50 ms (open) and from 75 to 34 ms (close). Frames over 25 ms went from 47 to 14.
- Middle-click to close a tab works through one event monitor instead of an AppKit
  view in every row. SwiftUI rebuilt its keyboard loop over all those views on every
  animation frame, which made each extra Profile slow the sidebar down.
- A pane's crash screen is built only while its page has crashed. Before, every pane
  kept its hidden planet animating.

**Fixed**
- The split-view smoke test no longer finishes while the tab it just closed is still
  selected. It failed most runs.

**Developer**
- `BENCH_ONLY=library scripts/bench.sh` times folder toggles and Library
  open/close/scroll against 155 generated downloads. `USUN_BENCH_PROFILES=n` adds n held
  Profiles, and `USUN_BENCH_FRAMES=1` logs every frame's length.

### 2026-12-21 (History)

**Added**
- History page (⌘Y, History › Show Full History, or type `chrome://history`): this
  Profile's pages grouped by day (Today, Yesterday, then dates), newest first, loading more
  as you scroll. It has search, ✕ on hover to forget a page, Clear (Last Hour, Today, All
  Time…), a right-click menu, and click to open (⌘-click for a new tab). It is a real tab
  with a clock icon, so Back, Forward and restore work. A second ⌘Y selects the open one.
- The address bar opens `chrome://` pages (`chrome://version`, `chrome://gpu`, …) instead
  of searching for them.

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
  counts; All set shows the new Profiles with their icons and the totals.
- A fresh start (Start fresh, or nothing to import) leads to Make it yours: the first
  Profile's colour, light or dark, icon and name, with a live preview of the sidebar.
- On the way out of the first launch, "Hello, World" writes itself on in the brand
  gradient over the starfield, then the screen fades into the browser.
- Blank tabs show a start page in the same look: a greeting and the date, a search field
  you type into (Enter opens the address or searches; the Profile's history comes up
  underneath, ↑↓ to pick, Esc to clear; ⌘L on a blank tab focuses it) and the Profile's
  most visited sites as tiles.
- While the card is up, the whole window is dimmed; its title strip still drags it and
  ⇧⌘W / ⌘M still close or minimize it; other menu commands for that window are off, and
  closing the window stops an import in progress.

**Changed**
- File › Import from Another Browser… opens the same card (from Bring your stuff over)
  instead of the old checkbox sheet.
- A new install's first Profile is Cosmic Violet (#6366ff), dark, lightly tinted, with no
  grain and full glass; new Profiles (Create a Profile, imports without a theme) start with
  full glass. Existing Profiles keep theirs.
- Library › Suggest loads the contact form's embedded version (`?embed=1`).
- Edit Profile opens the same in-sidebar panel as Create a Profile (titled Edit Profile,
  with the Profile's own icon, Save, and Delete Profile… when it isn't the last one)
  instead of a separate sheet. Create a Profile starts in the same violet, full-glass look,
  with an icon no Profile uses yet.
- The crashed-tab screen has the starfield, a floating cracked planet and a glowing Reload.
- A window with no tabs shows the start page too (its search and sites open a new tab)
  instead of "No tabs open".
- The Library's Suggest bar is a small night sky: a sparkle badge, "Have an idea?" and a
  gradient arrow that slides on under the pointer.

**Fixed**
- A blank tab's page no longer takes the keyboard when it loads, so the start page's search
  keeps it: the sidebar's address, ⌘L and a new tab put the cursor there.
- Clicking the sidebar's address on a blank tab jiggles the start page's search bar with a
  glowing ring as the cursor lands there (not with Reduce Motion).
- The start page and the crashed-tab screen fit their pane: they no longer grow wider than
  it and push the greeting and search off-centre.
- Favorites are always shown: with none yet, the sidebar has a row of four empty slots to
  click (adds the shown tab) or drop a tab on. A blank tab's slot opens the New Tab bar.
- Crash log and reports: every page or app crash is written to `crashes.log` in the data
  folder (Help › Show Crash Log). The crash screen has **Report this crash**, which opens a
  GitHub issue filled in with the versions, the site's host and the crash status. After an
  app crash, the next launch offers to report it with the crashed thread from macOS's crash
  report. Nothing is sent without the user. Task Manager kills aren't counted.

### Releases on GitHub (2026-12-21)

**Added**
- `make publish` builds the `.dmg` on this Mac and creates a draft GitHub Release: it tags
  `v<version>` (from `MARKETING_VERSION`), uploads `Usun-Browser-<version>-arm64.dmg` with
  `SHA256SUMS.txt`, and takes the notes from the version's `## [x.y.z]` section of this file
  plus install steps. It refuses to run off a clean, pushed `main`, for a version already
  tagged, or without the codec build of Chromium. Steps are in the README ("Making a release").
- `scripts/release.sh [version]` does a whole release in one go: sets the version, turns
  `## Unreleased` into that version's section, commits, pushes `main`, runs `make publish`
  and asks whether to publish the draft. Without a version it takes the current one if it
  was never released, otherwise the next patch version.
- The README has a Download section.
- The app now carries its own license (`LICENSE.txt`) and CEF's BSD license
  (`CEF LICENSE.txt`) in its Resources, beside Chromium's credits.

**Fixed**
- An incremental build could leave the app's signature not covering the files the CEF
  bundling step copied in ("a sealed resource is missing or invalid"); that step now re-signs
  the app last. `make dmg` refuses an app whose signature doesn't verify.

### Installer disk image (2026-12-21)

**Added**
- `make dmg` packs the Release build into `build/Usun-Browser-<version>.dmg`. Opening it
  shows a designed install window (640 × 400 below the title bar): a starfield with
  four-point stars, a cratered Mercury horizon with a cyan-to-violet rim of light, the title
  **Install Usun Browser**, a glowing dotted arrow from the app to Applications, and
  *Explore · Build · Evolve*. It is sharp on Retina screens, and the disk shows the app icon.
- Finder always draws icon names in black on a custom background (even in Dark Mode), so
  each name sits on a light label to stay readable.
- The design's source is `icon-src/dmg/background.html`; `icon-src/dmg/render.sh` renders it
  into the committed `background.tiff` with headless Chrome.
- The app and the image are not notarized yet; the image is signed only when
  `USUN_SIGN_IDENTITY` is set.

### Library button: newest downloads on hover (2026-12-21)

**Added**
- Hovering the Library button shows the 4 newest downloads above it, as in Arc: running
  downloads first with their progress, then files with a thumbnail and how long ago they
  came ("3 days ago", "Yesterday", "Just now"). A click opens
  the file (a running download opens the Library); files can be dragged out. The list
  stays while the pointer is on it and goes 0.3 s after it leaves.
- The list has the sidebar's theme colour behind it, so tabs don't show through, fading
  to transparent over its top 44 points.

### Library redesign: Arc layout, wider while open, Suggest page (2026-12-21)

**Changed**
- The Library is laid out as Arc's: a column of sections on the left (Media, Downloads:
  a large symbol over the name, a soft highlight when chosen, a light lift on hover) and
  the section beside it, with a search field and a Filter button ("Filter", or the chosen
  kind). Media's filter offers Images and Videos.
- The sidebar widens to 420 points while the Library is open and slides back when it
  closes. Dragging the edge while it is open sets the Library's own width (kept; 320–640;
  double-click resets it).
- Media: 3 square tiles a row; hover lifts the tile and shows the file name.
- The download progress bar glows Astral Blue.

**Added**
- Suggest: a bar fixed under the Downloads and Media lists, a glowing 💡 with "Have an
  idea for Usun? Suggest a feature →" (lifts and glows more on hover). It shows the
  Usun site's feature-idea form (usun.galto4ir.dev/contact) in the Library, in the current
  profile. Links to other sites open as tabs. When the page can't be loaded, or answers
  with an error, a message with Try Again shows instead. The page is made only when shown
  and closed with the Library.
- Engine: a tab knows its main frame's load result (HTTP status or network error).

### Library button, wider sidebar, Media grid fix (2026-12-21)

**Changed**
- The Library button (bottom left) is a box with a photo and a sparkle in it. On hover
  they pop out of the box with a spring, the sparkle glows Astral Blue and the button
  gets a soft blue outline. With Reduce Motion on, only the glow and outline change.
  While a download runs it shows the progress ring with a down arrow.
- The sidebar is 280 points wide by default (was 240), close to Arc's. A width you dragged
  yourself is kept.

**Fixed**
- Media: wide pictures spilled over their neighbours in the grid. Each tile now crops its
  picture to the square.

**Checked, no change**
- Graphics memory (Task Manager): it rises to 500–750 MB while pages are scrolled or play
  video on a 5K display and falls back to about 110 MB when idle; Chromium frees it by
  itself. Capping Chromium's graphics budget (force-gpu-mem-available-mb) didn't help.

### Memory Saver: every tab sleeps, sooner; memory pressure (2026-12-21)

**Changed**
- Pinned tabs and Favorites sleep too. Before, only Today tabs did, so every pinned page
  you had opened stayed in memory until quit. A sleeping tab keeps its row, title and
  icon, and loads again when selected.
- Tabs sleep after 15 minutes instead of 30. App menu › Sleep Tabs After sets it: 5 or
  15 or 30 minutes, 1 or 2 hours, or Never.
- The selected tab of a profile the window isn't showing now sleeps too. Before, it
  counted as "selected" and stayed loaded forever, one page for each profile you had
  visited. Its idle time counts from when you left the profile, and switching back loads
  it again.

**Added**
- A tab's right-click menu has **Keep Awake** (Pinned, Today, Favorites and split cells),
  for chat apps such as Teams or Slack that must keep notifying. These tabs never sleep.
- Memory pressure: when macOS warns that memory is short, background tabs idle for
  5 minutes or more sleep at once. When memory is critical, every background tab sleeps.
  The tab on screen, tabs playing sound, in picture-in-picture, with DevTools open or
  kept awake are never put to sleep.
- `scripts/bench-memory.sh` (smoke scenario `bench-memory`) opens 9 real sites and
  measures. On an M3 Pro: 1720–1840 MB in 21 processes with all loaded; 330 MB in
  8 processes 30 s after the background tabs sleep (−80%). Chromium ends a sleeping tab's
  renderer and service workers over about 30 s.
- The smoke scenario `sleep` also checks that a pinned tab sleeps and a tab kept awake
  doesn't.

### Library: Downloads and Media (2026-12-21)

**Added**
- Downloads work. Until now Chromium cancelled every download without a word, because
  Usun had no download handler. Files now save straight to `~/Downloads` with no dialog.
  If the name is already taken, the file is saved as `name (1).ext`, `(2)`… When a
  download finishes, its address is written to the file's "Where from" metadata, as
  Finder shows it.
- The Library opens from the new tray button at the left of the profile bar, or with
  ⇧⌘J (Window › Downloads). It fills the sidebar, as in Arc, and Esc or ‹ goes back to
  the tabs. It has two parts:
  - **Downloads:** running downloads come first, with a progress bar and
    "41% · 18.3 of 43.6 MB · 2.1 MB/s", plus pause/resume, cancel, and retry after a
    failure. Below them is the whole `~/Downloads` folder, grouped by day (Today,
    Yesterday, N days ago, then by month). Each file shows a Quick Look thumbnail and
    "Kind from site". There is a search field and a filter (images, videos, documents,
    archives). Click a file to open it, right-click for Open, Show in Finder, Copy and
    Move to Trash, or drag it out. The list refreshes by itself when the folder changes.
  - **Media:** a thumbnail grid of the images and videos in Downloads.
- While a download runs, the tray button shows a progress ring. A dot means a download
  finished that you haven't looked at yet.
- Quitting during a download asks first ("Cancel Downloads and Quit" or "Keep
  Downloading").
- The new smoke scenario `download` checks two downloads with the same name: both are
  saved, the second as "(1)", and the Library lists them. UsunCore has new
  `DownloadsLibrary` unit tests.

**Notes**
- Chromium still allows only one download that a page starts by itself without a click
  (its "multiple automatic downloads" protection). Downloads you click are not limited.

### Picture-in-picture: comes back reliably; close button works (2026-12-20)

**Fixed**
- Coming back to the video's desktop (Space), or to its tab, closes picture-in-picture
  again. Before, macOS often made the floating picture-in-picture window the main window
  on return. Usun counted its own window as seen only while it was main, so the video
  stayed in picture-in-picture while its tab was showing. Now the window counts as seen
  while Usun is active and the window is on screen, unless another browser window is
  main.
- Coming back before picture-in-picture had finished opening (a quick switch there and
  back, YouTube takes a moment) left the video in picture-in-picture. The tab now
  remembers and brings the video back as soon as it opens.
- The ✕ on the sidebar's picture-in-picture row closes it. The row's click (back to the
  tab) took the click instead; the row and the ✕ are now two separate buttons. Leaving
  and closing also go through DevTools, so no page script or policy can stop them.

**Changed**
- The picture-in-picture row leaves out the unread count that sites such as YouTube put
  before the title ("(39) Gremlin…" shows as "Gremlin…").
- The smoke scenario `pip` checks the quick there-and-back; it fails without the fix.

### Sidebar in SF Pro; picture-in-picture on desktop switch (2026-12-20)

**Changed**
- Interface text (the sidebar, command bar, menus' panels) uses SF Pro, the macOS system
  font, as Arc does, instead of Inter. Tab rows are 14 pt regular and folder rows 14 pt
  semibold, so folders stand out. Headings keep Sora.

**Fixed**
- Switching to another desktop (Space) now sends the playing video to
  picture-in-picture. Before, the app stayed active and the window main, so nothing
  happened. A window wholly covered by other windows counts as not seen too. Coming
  back to the browser's desktop brings the video back.
- The picture-in-picture window is put on every desktop again on each desktop switch,
  so it is always on the desktop you're on. The smoke scenario `pip` checks this setting
  is still there after the window was shown again.

### Picture-in-picture: follows you, opens top-right (2026-12-20)

**Fixed**
- The picture-in-picture window now shows on every desktop (Space) and over full-screen
  apps, as in Chrome. Before, it stayed on the desktop the browser was on when you
  switched desktops.

**Changed**
- The picture-in-picture window opens in the top-right corner of the screen you're on
  (the one with the pointer), 16 pt from the edges and below the menu bar. After that it
  stays wherever you drag it.
- The smoke scenario `pip` checks both.

### Picture-in-picture: back to the right tab (2026-12-20)

**Fixed**
- "Back to tab" in the picture-in-picture window now takes you to the video's tab. You
  stay on the screen or Space you're on until you click it; then Usun comes forward and
  brings the tab's window forward on its own screen and Space (restoring it if it was
  minimised), switches to the tab's Profile and selects the tab. Before, it didn't go to
  the tab. Closing picture-in-picture with its ✕ pauses the video and stays where you are.
- The smoke scenario `pip` now checks "back to tab" and that closing doesn't switch tabs.

### Automatic picture-in-picture (2026-12-20)

**Added**
- A video playing with sound in a tab you leave goes to a floating, resizable
  picture-in-picture window. You leave a tab by switching tab or Profile, switching to
  another app, hiding Usun, or minimising or leaving the window. Coming back to the tab
  closes the picture-in-picture window and the video goes on playing in the page. The
  chosen video is the page's largest playing, unmuted video of at least 200×120; muted
  autoplay videos are left alone.
- The sidebar's bottom section, above the memory line, lists each video in
  picture-in-picture. Click the row to go back to its tab (switching Profile if needed);
  its ✕ closes the window and pauses the video.
- App menu › Automatic Picture in Picture turns it on or off (on by default).
- A tab with a video in picture-in-picture is never put to sleep.
- Smoke scenario `pip` (tests/Fixtures/pip.html); unit tests for `AutoPictureInPicture`.

### Video codecs: H.264 and AAC (2026-12-19)

**Added**
- Usun runs on CEF built with H.264/AAC (`scripts/build-cef-codecs.sh`), so mp4 video
  plays on Instagram, Facebook, X and most other sites. Before, the official CEF build
  left these codecs out ("Sorry, we're having trouble playing this video",
  MEDIA_ERR_SRC_NOT_SUPPORTED). The codecs are patented: fine for own use; check
  licensing before distributing Usun.
- Smoke scenario `codecs`: tests/Fixtures/codecs.html asks the engine whether it plays
  H.264, AAC and VP9; it runs only when vendor/cef is the codec build.

**Fixed**
- `scripts/build-cef-codecs.sh` finishes a Chromium download that was stopped part-way
  before building. automate-git (with --no-chromium-history) downloads only into an empty
  folder, so after a stop every later run failed on CEF's patches ("v8_build.patch failed
  to apply"). A marker file, vendor/cef-src/.chromium-synced, records a finished download.

### Task Manager (2026-12-16)

**Added**
- Task Manager window (Window ▸ Task Manager, ⇧Esc, or a click on the memory meter at
  the bottom of the sidebar): every loaded tab of every window and profile, with the
  memory and CPU of the process it runs in, most memory first; tabs sharing a process
  are one row. Only tabs are listed; Usun itself and Chromium's helper processes are in
  the bar at the bottom, which shows where the total goes, so it adds up: Tabs,
  Usun, Graphics (Chromium's graphics process, often the biggest part) and Other
  (network, storage, parts of pages from other sites), with a legend. Hovering a legend
  item shows a card explaining it. It reads every 1.5 s, only while open.
- End (on a row) or End Process (⌫) ends a tab's process at once, like Force Quit, a
  frozen page included: the Task Manager runs in the browser, not in the page. The tab
  shows as crashed with Reload; the rest of the browser goes on.
- A page that hasn't handled input for 15 seconds (Chromium's hang monitor) is marked
  "Not responding" in the Task Manager. No Chrome-style dialog interrupts.
- The memory meter looks like a button: a › at its end, and under the pointer a
  rounded background, brighter text and "Task Manager"; it dims while pressed.
- The Profile icons at the bottom of the sidebar show the pointing-hand cursor.
- The Profile icons at the bottom of the sidebar are centred (they scroll once there
  are too many to fit).
- Smoke scenario `task-manager`: frozen.html (an endless loop) is listed, ended, and the
  browser loads the next tab.

### Building CEF with H.264/AAC (2026-12-16)

**Added**
- `scripts/build-cef-codecs.sh` builds the pinned CEF from source with the proprietary
  codecs (H.264, AAC, HEVC) that the official downloads leave out, so Instagram, X and
  other mp4 video can play, and installs it into vendor/cef. Hours and ~100 GB of disk;
  the codecs are patented: fine for your own use, check licensing before distributing.
  `fetch-cef.sh` leaves such a build alone.

**Fixed (in the script, before its first successful run)**
- It built only `cefsimple`; CEF's packaging takes the framework from `cefclient`, so the
  archive came out without it. It builds `cefclient` now, checks the archive for the
  framework before replacing vendor/cef, and never deletes the source itself.

### Empty slot in Favorites (2026-12-16)

**Added**
- Empty tiles with a + fill the rest of the favorites' last row (dashed outline, brighter
  under the pointer), as in Arc; a full row has none. A click adds the shown tab to Favorites; if it is a favorite
  already, it opens a new tab. Tabs can be dropped on it too.

### Glass: see the desktop through the window (2026-12-16)

**Added**
- Each profile has a Glass setting (theme picker, Edit Theme Color… and Edit Profile): how
  much of the desktop shows through the window, blurred, as in Arc. At 0 the background is
  solid; at full glass it is drawn at 25%. Existing profiles keep the look they had
  (16%, the window's 88% background). Saved per profile; schema v6 adds the column.

### Create a Profile in the sidebar (2026-12-16)

**Changed**
- New Profile (+ menu, ⇧⌘N, Profile menu) no longer opens a dialog: "Create a Profile"
  opens in the sidebar itself, as Arc's "Create a Space": a picture and a line about
  profiles, the name with its icon (click it to choose an emoji), Choose a Theme (colour,
  Light | Dark, Intensity, Grain; it folds open), and Create Profile / Cancel at the
  bottom. The panel is drawn in the theme being chosen. Return creates, Esc cancels;
  profile swipes are off while it is open. Edit Profile keeps its dialog.
- The panel follows the USUN brand: the Usun mark (Mercury and its star) at the top, the
  title in Sora, and Create Profile in the logo's deep navy (#000F36, from the logo's sky).
- Choose a Theme opens a dark theme picker beside the sidebar, as in Arc: a dotted pad to
  tap or drag on for any colour (hue across, strength down; a ring marks the chosen one),
  Light / Dark at its top, the palette's colours, and Intensity and Grain sliders in the
  chosen colour. The row shows the chosen colour.
- For development: `USUN_SNAPSHOT_REVEAL=theme` also pictures the theme picker
  (`<path>-popover.png`).
- While it is open the sidebar becomes frosted glass in the theme being chosen, as in Arc
  (the desktop blurred through it), and shows only the panel: tabs, memory meter and
  profile icons are hidden until Create or Cancel. The page stays as it is.
- For development: `USUN_SNAPSHOT_REVEAL=create` pictures the panel.

### Smaller profile icons and a New menu (2026-12-16)

**Changed**
- The profile icons at the bottom of the sidebar are smaller and all the same size (the
  shown one no longer grows); a soft background shows only under the pointer, as in Arc.

**Added**
- The + at the bottom of the sidebar opens a New menu, as in Arc: New Profile (⇧⌘N),
  New Folder, New Split (⌘D) and New Tab (⌘T). The + turns into an × while it is open.

### Steady command bar (2026-12-16)

**Fixed**
- The command bar's field no longer jumps up and down while you type or clear it. The rows
  changed first and the panel was resized a moment later; in between, the content was
  centered in the old size. The content is now pinned to the top, and the panel is resized
  in the same update as its rows.

### Profile icons without the pill; solid slid-out sidebar (2026-12-16)

**Changed**
- The profile icons at the bottom of the sidebar have no highlight pill any more (as in
  Arc): the shown profile's icon is in colour and a little larger, the others small, grey
  and dim. The icon of a profile sliding in brightens as its sidebar comes in, and the old
  one dims, so the bar follows a swipe or a click smoothly instead of jumping.

**Fixed**
- With the sidebar hidden, sliding it out at the left edge showed it see-through, the page
  under it. Hidden, the sidebar is off-screen, and SwiftUI missed the change that makes it
  draw its own opaque theme colour; the window controller now sets it directly.
- For development: `USUN_SNAPSHOT_REVEAL=1` (or `2`, after a profile switch made while
  hidden) with `USUN_SNAPSHOT` pictures the slid-out sidebar.

### Profile swipe without the pause halfway (2026-12-16)

**Fixed**
- After a swipe, the sidebar no longer stops halfway before reaching the new profile. The
  switch (its page, Chromium's view) cost the main thread tens of milliseconds right at
  the lift and froze the slide; now the new profile's sidebar slides fully in first and
  the switch happens once it is there. Lifting the fingers now costs 4 ms. A swipe that
  starts while one is still sliding finishes the pending switch at once.

### Arc-style top row and resizable sidebar (2026-12-16)

**Added**
- Drag the sidebar's right edge to make it wider or narrower (200–480 pt), as in Arc.
  Every window uses the one width, and it is remembered; double-click the edge for the
  standard 240 pt.
- A sidebar button right after the traffic lights hides the sidebar (as ⌘S does).
- Bigger sidebar text: tab and folder rows 14.5 pt (were 13.5), the address 14 pt, the
  Profile's name above the tabs 13.5 pt (was 12); rows are 34 pt tall (were 32).
- For development: `USUN_SNAPSHOT=<file.png>` saves a picture of the window 4 s after
  launch (no screen-recording permission needed).

**Fixed**
- The back, forward and reload buttons now sit in the traffic lights' row instead of a
  row below it. The empty strip above them took clicks, so double-clicking the top of the
  sidebar did nothing. It now zooms the window, or does whatever System Settings › Desktop
  & Dock says for a title-bar double-click, as in Finder.
- With the sidebar hidden, the close, minimise and zoom buttons hide too (as in Arc); they
  come back with the sidebar, or while it slides out at the left edge. In full screen they
  stay in macOS's bar.
- Smoother sidebar hide and show (⌘S, and sliding out at the left edge): the slide is a
  Core Animation move run by the window server on the GPU, not by the main thread that
  Chromium shares, so a busy page can't make it stutter. The sidebar keeps its width and
  the page is resized once instead of on every frame. Before: longest frame 57 ms, 46
  slow frames (over 25 ms) in 10 toggles; now 0 (`scripts/bench.sh`, new "sidebar
  toggle" line, which also checks where both end up).
- The sidebar slide is slower and softer: 0.35 s (sliding out at the left edge 0.28 s)
  with a curve that starts gently and settles slowly, instead of a quick 0.2 s snap.
- Profile swipe: the profile you leave now slides out beside the new one. It used to be
  hidden the moment the fingers lifted and fly off to the side while fading (the views
  were laid out for the slide's end, where it no longer counts as in). A cancelled swipe
  had the same glitch for the profile sliding back; fixed too.
- For development: `scripts/bench.sh`'s app has a `bench-swipe` scenario: two-finger
  profile swipes sent step by step as the trackpad does, to a profile already shown and to
  one shown for the first time, with the frames timed and (`USUN_SNAPSHOT_DIR`) pictures.

### Sleeping tabs (2026-12-16)

**Added**
- Today tabs you haven't shown for 30 minutes go to sleep: their page closes and frees its
  memory, while the tab keeps its place, title and icon (dimmed). Clicking it loads the page
  again. Checked every minute, in every window and every Profile.
- Never put to sleep: Pinned tabs (and folders), Favorites, the shown tab and the rest of its
  split, tabs with DevTools open, crashed tabs, and tabs playing sound. A split sleeps only as
  a whole.
- "Playing sound": before a tab sleeps, the app asks each of its frames (embedded players
  too) whether an audio or video element plays unmuted. Each page frame notes the elements
  that start playing, also ones not in the page (`new Audio()`), from before the page's own
  scripts run.
- Hovering a sleeping tab's title says "Asleep: uses no memory. Click to load it again".

**Notes**
- A page that slept loses its scroll position and back/forward history, as in Chrome's
  Memory Saver. Unsaved text typed into a page is lost too: keep such a tab pinned.
- Sound made only through the Web Audio API (some games and editors) isn't detected.

**Tests**
- `TabSleeper` (which tabs sleep): 5 unit tests.
- New `sleep` smoke run: with the clock 31 minutes on, an idle tab sleeps and keeps its row,
  a tab playing sound stays awake, the shown tab stays; shown again, the sleeping tab loads.

### Smoother Profile and tab switching (2026-12-16)

**Changed**
- Every Profile the window holds (shown before, or prepared beside the shown one) keeps
  its sidebar built. A switch now moves and shows sidebars instead of building the new
  Profile's rows from scratch, and the Profile coming in slides in as its live sidebar,
  not a still copy. Measured on the optimized build with 20 tabs in each of two Profiles:
  the switch call went from ~50 ms to ~23 ms, the longest frame from ~80 ms to ~46 ms;
  a tab switch call from ~11 ms to ~8 ms.
- The window title is set only when it changes (it was set twice on every tab switch).
- `make run` now builds and opens the optimized (Release) build, the one to use day to
  day: the Debug build's SwiftUI is several times slower. `make run CONFIG=Debug` opens
  the debug build.

**Tests**
- `scripts/bench.sh` also measures switching (`bench-switch`): tab switches among four
  tabs and Profile switches, each timed by the window's frames (longest frame = the
  stutter you see).

### Memory meter (2026-12-15)

**Added**
- A memory line at the bottom of the sidebar, above the Profile icons: how much memory the
  whole browser uses and its share of the Mac's RAM, e.g. "1.4 GB · 9% of 16 GB", over a
  thin bar of that share. It counts the app and every process under it (pages, GPU,
  network and other helpers) as Activity Monitor's Memory column does, every 2 seconds,
  and only while a window shows it. Hover it for a sentence with the same figures.
- Hovering a tab's title shows the memory of the process its page runs in ("Memory:
  420 MB"; tabs of the same site can share one), or "Not loaded: uses no memory".
- The renderer helper tells the app which process a page runs in each time the page
  starts loading (`usun.renderer.pid`).

**Tests**
- `MemoryUsage` (formatting, share, process tree): 6 unit tests.
- The `page` smoke run checks that the tab knows its page's process, that the process is
  one of the app's, and that the meter's total includes it.

### Faster Profile switching (2026-12-15)

**Changed**
- Switching Profile changes the page at once, as in Arc: on a click, ⌥⌘↑/↓, ⌥⌘1–9 or when
  a swipe is released past the threshold. Before, the page waited for the sidebar's slide
  to finish (about 0.4 s). The sidebar then settles from where it was, the old Profile's
  sidebar sliding out beside it, in 0.3 s and without overshoot; a swipe's speed carries
  into the settle.
- The main window prepares the Profiles beside the shown one, one second after each switch
  and after launch: their tabs, and the page each will show, load in the background, so the
  first switch to them is instant too. A prepared Profile that is no longer beside the
  shown one, and was never shown, is let go. This costs memory for up to two pages (one per
  neighbour; roughly 50–150 MB each).

**Tests**
- The `profiles-check` smoke run checks that the neighbour Profile is prepared and that
  switching to it shows its page already loaded.

### Fix: dragging into folders inside folders (2026-12-15)

**Fixed**
- Dropping into a folder inside another folder works at any depth. A tab or split row has a
  top half (drop before it) and a bottom half (after it), so the end of a nested folder can
  be reached; before, drops below a nested folder's last tab fell out to the outer folder.
- A folder row: top quarter before the folder, middle into it (at its end), bottom quarter
  after it, or the start of its contents when it is open.
- An empty folder's "Empty" line takes drops.
- A folder opens when something is dropped or moved into it ("Move to Folder" too), so the
  tab doesn't vanish; a closed folder springs open when a drag rests on it (0.6 s).
- While dragging, a blue line shows where the drop goes (at its depth), or an outline
  shows the folder it goes into.
- A nested row's indent takes drops too.

**Internals**
- `TabList.drop(_:on:zone:)` and `TabList.dropZone(atY:height:folder:)` hold the rules,
  with 16 unit tests (TabListDropTests).

### Fix: crash on "Sign in with …" prompts (2026-12-15)

**Fixed**
- The app crashed when a site asked for a FedCM sign-in (the browser's own "Sign in with
  Google"-style account prompt) and you were signed in to that provider. Chrome's account
  dialog needs a Chrome window around the tab, which an embedded tab doesn't have. FedCM is
  now turned off, as in Chrome with third-party sign-in blocked: the site's request is
  refused and it falls back to its own sign-in button or popup.

**Tests**
- New smoke run `fedcm`: a page on `http://localhost` asks a local identity provider
  (`scripts/fedcm-idp.py`) for a sign-in; the app must not crash and the request is refused.
- Smoke runs launch with `-ApplePersistenceIgnoreState YES`, so the macOS "reopen windows?"
  alert after a crash of the real app can't hang them.

### Plan 4: split view (2026-12-15)

**New**
- Split view: two to four tabs of a Profile side by side or stacked. ⌘D splits right and
  ⇧⌘D splits down; the new pane opens the command bar (pick a tab of this Profile and it
  moves there, or anything else opens there; Esc removes the empty pane). Each split
  divides the focused pane, so rows and columns nest. The command bar has the commands
  Split Right, Split Down and Separate Tabs too.
- Drag a tab from the sidebar onto the left, right, top or bottom of a pane to split there.
- The focused pane has a thin Astral Blue ring; click a pane or use ⌥⌘← / ⌥⌘→. The
  address, ⌘L, reload, back and forward, zoom and DevTools act on it. Each pane has its own
  docked DevTools and crash panel.
- Drag the gaps between panes to resize (at least 15%); double-click one to make its sides equal.
- In the sidebar a split is one row with a cell per pane; it moves, pins and goes into
  folders as one. Its menu: Remove from Split, Copy Link, Separate Tabs, Move to Folder,
  Close Split. Remove from Split keeps the rest of the split in view. ⌘W closes the
  focused pane; a split of one tab ends. A Today split is
  archived when all its tabs have been idle for 12 hours.
- Splits are saved (schema v5: a `splits` table and `tabs.split_id`) and restored at launch;
  a damaged split is repaired from its tabs.

**Changed**
- Developer › Toggle Dock is now ⌥⇧⌘D (⇧⌘D is Split Down).

**Tests**
- Unit tests for `SplitLayout`, `SplitFrames`, splits in `TabList`, archiving and schema v5.
  New smoke run `split-view`: split, relaunch, close.

### Fixes (2026-12-15)
- The two-finger swipe on the sidebar now goes the other way: fingers left bring in the
  previous Profile, fingers right the next one.

### Plan 2C: Arc-style sidebar (2026-11-27)

**New**
- The empty parts of the sidebar, the top row next to the traffic lights and the window frame
  work like a title bar, as in Arc: drag to move the window, double-click to zoom it (or do
  what System Settings › Desktop & Dock › "Double-click a window's title bar" says).
- Profile themes: each Profile has light or dark content, an intensity and a grain
  (`ProfileTheme`), with the sidebar colours worked out in one tested place. Text always
  has at least 4.5:1 contrast. Existing Profiles get a dark theme at 25% intensity, close
  to today's navy look.
- Profile icons can be an SF Symbol (`symbol:<name>`) as well as an emoji (`ProfileIcon`),
  with a list of 64 symbols for the picker and a mapping for Arc's icon names.
- Favorites and nested Pinned folders in the tab list (`TabList`: favorites, a Pinned
  tree, Today). ⌘1–9 go through favorites, then Pinned depth-first, then Today. Only Today
  tabs archive, as before.
- Schema v4: the theme columns on `profiles`, a `folders` table, and `tabs` rebuilt with
  the `favorite` section and each tab's folder. Foreign keys are off during the migration
  and checked before it commits; a v3 database keeps every Profile, tab, setting, history
  entry and bookmark (tested on a v3 file with data in every table). Rows the check finds
  pointing at missing rows are removed (see Fixed); if any remain, the update is undone
  and the file is left as it was.
- A per-Profile site icon cache (`FaviconCache`, `Favicons/<profile>/<sha256(host)>.png`
  in the data folder): PNGs only, at most 64 KB, http and https pages only. A deleted
  Profile's icons are removed with its folder at the next launch.
- Each Profile's theme is drawn in the window, as in Arc: the frame and sidebar are
  vibrancy (the desktop blurred through the window) under the theme colour at 88% and its
  grain; the page stays in its opaque rounded card. During a Profile slide the colour
  blends toward the Profile coming in.
- Sidebar text, icons, the selection pill and hover come from the Profile's palette, so a
  light theme gets dark text. The window's appearance (menus, alerts, text fields) follows
  the theme and switches with the Profile. The command bar and the Profile and import
  sheets keep their dark style.
- Profile icons that are SF Symbols or a letter are drawn as such (not as text); the shown
  Profile's icon sits in the selection pill.
- Arc's sidebar layout: the address pill, the favorites grid (four rounded tiles to a
  row, the selected one in the selection pill; a click selects the tab), a small Profile
  label row (icon and name; "…" on hover and a right-click give Edit and Delete Profile),
  Pinned with its folders, the divider with Clear, "+ New Tab", then Today. The big title
  row is gone. Rows are 32 pt, Inter 13.5 medium.
- Pinned folders: a folder row (folder icon, filled while open) opens and closes with a
  click, and that is saved; children are indented 14 pt per level; an open empty folder
  shows "Empty". Dragging a tab onto a tab inside a folder puts it there.
- Site icons: tabs that haven't loaded show the icon saved for their site; live icons
  are saved (PNG, at most 64 × 64, http and https only) as pages load.
- The sliding copy of a neighbour's sidebar during a Profile switch has the same layout
  (favorites as tiles, folders open or closed as saved, saved site icons).
- Folders and favorites can be changed: "New Folder" (top of Pinned, or "New Folder
  Inside" a folder, which opens) starts with its title being edited in place;
  double-click renames a folder; "Delete Folder" deletes an empty folder at once and
  asks first ("Delete “BC” and its 5 tabs?") when it holds tabs, then closes them (⇧⌘T
  reopens them). A tab's menu has Add to Favorites and Move to Folder ▸ (every folder,
  plus New Folder); a tile's menu has Remove from Favorites (back to Pinned), Copy Link
  and Unload Tab.
- Drag and drop: a tab or folder dropped on a folder row goes inside it (on the row's
  top edge, before it); between rows it goes before that row; on the favorites grid a
  tab becomes a favorite, and a tile dragged onto Pinned or Today leaves Favorites.
  Folders stay in Pinned and can't go into themselves.
- The Profile menu, as in Arc: Change Profile Icon…, Rename Profile…, Edit Theme Color…,
  New Folder, Edit Profile… and Delete Profile…, on the label row ("…" and right-click),
  on the sidebar's empty area and on each Profile icon at the bottom. Rename edits the
  name in place on the label row (also by double-clicking it); from another Profile's
  icon the window switches to that Profile first.
- The icon picker popover: Emoji | Icon and a trash button (back to the name's first
  letter in a circle); the Icon tab is a grid of the 64 symbols, 8 to a row, white, the
  chosen one in a lighter square; the Emoji tab has the palette's emoji, a field and
  "More…" for the system emoji picker. A choice is saved at once.
- The theme editor popover: the palette's colours and a colour well, Light | Dark, and
  Intensity and Grain sliders. The sidebar and window follow as you change them; the
  theme is saved when the popover closes. The Edit Profile sheet has the same Light | Dark
  and sliders, and keeps a symbol or letter icon (shown first in its icon grid).

**Changed**
- Arc import keeps the Space's Pinned folders (nested, in order), puts the Arc profile's
  favorites in Favorites (still for the first chosen Space of that profile), and brings
  the theme (colour, light or dark, intensity, grain) and named icons (as SF Symbols).
  Each tab's icon from Arc's own cache (`SidebarItemsFaviconCache`, read from a copy,
  PNG ≤ 64 KB) goes into the new Profile's site icon cache. Chrome, Brave and Edge
  imports are unchanged.
- The window now saves folders and favorites with the tabs, so imported folders, their
  open or closed state and favorites survive a relaunch (before, the tabs were restored
  without their folders).
- Archiving (idle tabs, Clear, Archive Tab) now saves the folders in the same
  transaction (`BrowserStore.archive(_:keepingOpen:folders:profileID:)`): before, a
  folder made since the last save made the archive fail.

**Fixed**
- Site icons no longer outlive the history: Clear History… also removes the Profile's
  saved site icons (the icons of the window's open tabs are saved again), and at launch,
  after old history is pruned, icons of sites in neither the history nor an open tab are
  removed.
- The selected tab never disappears into a closed folder: it stays in the sidebar under
  the folder, at its own depth (only that tab), until the folder is opened.
- The selection pill and hover follow the text actually drawn, not the theme's Light |
  Dark: a light theme on a dark colour (white text) gets the white 16% pill, a dark theme
  on a bright colour (dark text) the white 45% one; where a white pill would make white
  text hard to read, it is a black 12% pill. Text keeps 4.5:1 on the pill (tested).
- Theme edits are never saved early or lost: the theme editor's preview is kept apart
  from the saved Profile, so renaming the Profile or changing its icon while the editor
  is open saves only that; the theme is saved when the editor closes, and also when its
  window closes or the app quits with it open.
- The command bar shows another Profile's tabs with that Profile's icon as drawn
  elsewhere: its emoji, its SF Symbol, or its name's first letter (before, a symbol icon
  showed as the text "symbol:…" and a letter icon as nothing).
- Orphan rows no longer keep the app from opening its data: rows left pointing at a
  deleted Profile (possible only from writes made with foreign keys off) are deleted
  during the upgrade, with one log line per table giving the count, and the upgrade goes
  on. Only if references are still broken afterwards is it undone.
- "Delete Folder" on a folder with tabs is never silently ignored: if a sheet is on the
  window at that moment, the confirmation appears as soon as the sheet ends.
- Closing a favorite unloads it, as in Arc: ⌘W, the tile's "Unload Tab" (was "Close
  Tab") and a middle-click on the tile close its browser but keep the favorite, which
  loads its saved URL again when selected; the selection moves on as for a closed tab.
  "Remove from Favorites" is what removes it. Pinned and Today tabs close as before.

**Tests**
- Smoke: the profiles run makes its second Profile light and checks the window's
  appearance before and after the switch, and after the relaunch.
- Smoke: a relaunch after the import run (import-check) finds the imported favorite, the
  folder tree, the folder the first run closed still closed, and the saved icon of a tab
  that hasn't loaded.
- Smoke: the session run makes a favorite, a folder with a nested folder and a tab,
  closes the folder and archives a tab before saving; the relaunch checks the tree, the
  open states, the favorite, the archive and the ⌘1–9 order.
- Smoke: the profiles relaunch changes Profile 2's theme through the theme editor's
  model and checks that the window turns dark at once, that the store changes only on
  close, and that the menu's icon and rename actions are saved.

**Note**
- The saved data is upgraded to a new format (schema v4) on first launch; older builds can't open it afterwards.

### Plan 5A: import from Arc, Chrome, Brave and Edge (2026-11-27)

**New**
- File › Import from Another Browser… (quit the other browser first; an import always
  creates new Profiles).
- From Arc: each Space becomes a Profile with its name, emoji and colour, plus its
  pinned tabs and today tabs; folders become pinned tabs. Favorites belong to an Arc
  profile, so they go (pinned, first) to the first chosen Space that uses it.
- From Arc, Chrome, Brave and Edge: each profile's bookmarks, history and cookies (logins).
- Saved passwords are not imported, only counted.
- macOS asks once per browser for its "Safe Storage" Keychain key, used to decrypt cookies.
- A Stop button while importing: what was already imported stays, and the summary says
  the rest was not imported. An engine that doesn't answer can't hang the import.

**Privacy**
- The importer reads copies of the other browser's files; the originals are never changed
  (a test checks them byte for byte).
- Copies are symlink-safe: a link is followed to the real file, only a plain file is
  copied, and only a plain-file copy is opened.
- Copies left behind by an import that was killed are removed at launch (and before each
  import).
- Nothing leaves the Mac. Passwords are never read; decrypted cookies stay in memory until
  they are handed to the new Profile.

**Tests**
- 235 unit tests.
- New end-to-end `import` smoke run: a fake Arc install with a Space, tabs, a bookmark, a
  history entry and an encrypted cookie. A wrong key fails it.

**Not yet**
- Firefox, open tabs from Chrome-family browsers, and a first-launch import screen (Plan 5B).

### Fixes (2026-11-27)

- Docked DevTools no longer show an empty gray band between the page and DevTools: they
  now work as in Chrome. Drag DevTools' own edge to resize them; the size is remembered
  with DevTools' other settings in the Profile (our own divider and its saved sizes are gone).
- The command bar sits in the middle of the window and is larger (720 pt wide, bigger text
  and rows); results that jump to an open tab show a "Switch to Tab" arrow.
- Known: H.264 video and AAC audio don't play (the standard Chromium build we embed leaves
  them out), so many streaming sites show "video could not be loaded". Needs our own
  Chromium build; not done yet.

### Plan 3B: performance (2026-11-27)

**New**
- Release build: `make release` (optimized, same app).
- `scripts/bench.sh` measures launch to first page, opening 20 tabs and memory with
  throwaway data; results are in `docs/benchmarks.md`.
- Ad and tracker blocking, on by default for every Profile. The list (about 94,000 hosts
  from EasyList and EasyPrivacy, with their request-type and third-party limits and host
  exceptions, plus four Google ad hosts in `extra-hosts.txt`) is bundled and never
  downloaded; it loads off the main thread at launch. Pages you open always load. A shield
  in the address shows the count of blocked requests since the address last changed.
- App menu › Block Ads and Trackers turns blocking off everywhere; Bookmarks › Allow Ads
  on <site> (and the command bar command) allows one site. A change applies to every
  tab's next request.
- Measured on an M3 Pro: Release launch 216 ms, 20 tabs 609 ms, 2935 MB; Debug launch
  217 ms, 20 tabs 608 ms, 2931 MB (memory counts shared pages more than once).

**Fixed**
- The first blocklist extraction missed Google Analytics, googlesyndication.com and
  doubleclick.net; the list now keeps every host rule limited to request types and
  third-party, and adds the large Google ad hosts EasyList blocks only by path.
- Blocking now follows EasyList's request-type, third-party and exception rules, so sites
  like SoundCloud, otto.de, sentry.io and PayPal checkout aren't broken.

**Tests**
- New end-to-end smoke run `blocking`: listed hosts and their subdomains are blocked and
  counted, within their rule's request types and except `@@` hosts; others are not.
  Unit tests: 177.

### Plan 3: command bar, history and bookmarks (2026-11-27)

**New**
- Command bar: ⌘T opens it for a new tab, ⌘L (or a click on the address) edits the
  current tab's address. It finds open tabs (this profile first, then other profiles),
  archived tabs, bookmarks and history, plus commands (New Profile, Hide/Show Sidebar,
  Copy URL, Archive Tab, Bookmark This Page, Clear History…). ↑/↓ choose, Return opens,
  Esc closes. Typing an address puts "Go to" first; otherwise "Search" is last.
- The sidebar's address field is now an address pill that opens the command bar.
- History per profile, kept for a year and searchable by any part of a title or address
  (SQLite full-text search). History › Clear History… forgets the shown profile's history.
- Bookmarks per profile: Bookmarks › Bookmark This Page (⇧⌘B) toggles a bookmark.
- Search engine choice: app menu › Search Engine › Google, DuckDuckGo or Brave Search.
- Smarter addresses: a real top-level-domain list (`node.js` is a search, `nic.mn` and
  `монгол.мон` are addresses), IPv6 (`[::1]:8080`), `intranet:8080`, `example.com.`,
  spaces in paths, `/absolute/paths`, `view-source:` of any address, `mailto:` (opens Mail).

**Fixed**
- Signing in with a Google passkey crashed the app: macOS requires a Bluetooth usage
  description, now present along with camera, microphone and location descriptions.
- Redirected pages no longer leave an untitled entry in the history; a page's title is
  saved once it has loaded.
- Choosing another profile's tab in the command bar no longer leaves a blank tab behind or
  archives the chosen tab.
- Typing "close" and Return no longer archives the current tab (commands rank after this
  profile's matching tabs).
- `user:password@host` text is never sent to a search engine, and history and bookmarks
  never store a URL's user name or password.
- The command bar no longer opens on a background window when a profile is deleted.

**Tests**
- Unit tests: 169. New end-to-end smoke run `command-bar`: visits reach the history with
  their titles, and the bar finds and opens a page that is no longer open.
- Smoke runs stay in the background: they never take the screen or the keyboard.

### Plan 2B: profiles (2026-11-27)
- Several isolated Profiles (own cookies, logins, storage), switched by click, ⌥⌘1–9,
  ⌥⌘↑/↓ or a two-finger swipe on the sidebar; New/Edit Profile sheet; USUN brand look.
- DevTools: Inspect (⌥⌘I), View Source (⌥⌘U), docked right/bottom/left or in a window (⇧⌘D).

### Plan 2A: tabs (2026-11-25)
- Pinned and Today tabs saved and restored, auto-archived after 12 idle hours; ⌘T/⌘W/⌘1–9,
  reopen closed tab (⌘⇧T), rename, drag to reorder or pin.

### Plan 1: foundation (2026-11-24)
- CEF window with a sidebar, sandboxed pages, one tab, end-to-end smoke test.
