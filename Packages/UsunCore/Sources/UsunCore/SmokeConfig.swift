import Foundation

/// End-to-end smoke test settings, read from the environment:
/// USUN_SMOKE_URL (page to load), USUN_SMOKE_TITLE (title that means success),
/// USUN_SMOKE_OUT (result JSON path), USUN_SMOKE_TIMEOUT (seconds, default 30),
/// USUN_SMOKE_SCENARIO (page, session-write, session-check, profiles-write, profiles-check,
/// devtools, devtools-dock, devtools-close, passwords, sidebar-drag, command-bar, blocking, import, import-check, welcome, welcome-check, welcome-fresh, split-view-write, split-view-check, screenshot, default-browser, update-notice, window-frame, download-cancel or bench; default page),
/// USUN_SMOKE_HOLD (seconds to stay open after writing the result, default 0).
/// The import scenario also reads USUN_SMOKE_IMPORT_ROOT (a made-up stand-in for
/// ~/Library/Application Support) and USUN_SMOKE_IMPORT_PASSWORD (its Safe Storage password).
public struct SmokeConfig: Sendable, Equatable {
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
        /// Load `url` in the first profile, set a cookie there, create a second profile,
        /// switch to it and open tab-two.html; pass when that tab's title is `expectedTitle`
        /// and the cookie is in profile 1 only.
        case profilesWrite = "profiles-write"
        /// Run on the data of a profiles-write run: profile 2 is shown with its tab, profile
        /// 1's saved tab is smoke.html, and the cookie survived in profile 1 only; pass when
        /// the shown tab's title is `expectedTitle`.
        case profilesCheck = "profiles-check"
        /// Load `url`; once its title is `expectedTitle`, open DevTools for the tab. Pass
        /// when they are docked right of the page inside the window (nonzero size, loaded
        /// and connected, in the tab's profile, not a tab); the app then quits with them open.
        case devtools
        /// Like devtools, then move them: DevTools' own Dock side (bottom), ⇧⌘D (separate
        /// window), Dock side again (left), Open in Separate Window; each move keeps the same
        /// DevTools and is remembered. The app quits with the DevTools window open.
        case devtoolsDock = "devtools-dock"
        /// Load `url`, then open DevTools and close them three ways: the docked frontend's own
        /// close button, ⌥⌘I, and the red button of their separate window. Each time DevTools
        /// must go, the page fill the tab again, and the tab stay; pass after the third.
        case devtoolsClose = "devtools-close"
        /// Load `url` (login.html?send=… on http://localhost): the login it sends is offered
        /// and saved; login.html offers it and, once picked, has both fields filled; the same
        /// page on http://127.0.0.1 is offered nothing and can't be filled; the same login is
        /// not offered again, a new password is an update; pass then, on login-done.html.
        case passwords
        /// Load `url` (permissions.html on a local web server): it asks for notifications,
        /// gets them, shows one, and hears of the click, which brings its tab back; an idle
        /// tab of it stays awake; blocked, it gets nothing; the camera (a fake one) works
        /// once allowed; its cookies and storage are deleted; pass then.
        case permissions
        /// Load `url` with tests/Fixtures/extension: it runs on the page and is listed; its
        /// popup and service worker find the shown tab (not the newer one behind it), the
        /// popup takes its content's size and opens the options page as a tab, then closes;
        /// chrome://extensions opens in Chrome's window; quit closes that too.
        case extensions
        /// Load `url`, then drag tabs and folders over the real sidebar (SidebarDragCheck):
        /// every drop does what its marker showed, and no marker stays; then pass.
        case sidebarDrag = "sidebar-drag"
        /// Load `url` (title `expectedTitle`), then tab-two.html in the same tab. Both visits
        /// must be in the history with their titles; ⌘T's command bar must find `url` as a
        /// history result for "smoke", and choosing it must open it in a new tab and close
        /// the bar.
        case commandBar = "command-bar"
        /// Load `url` (blocking.html) with USUN_SMOKE_BLOCK_HOSTS=ads.usun-smoke.test; pass
        /// when its title is `expectedTitle` and the tab counted exactly 2 blocked requests
        /// (the exact host and its subdomain, not cdn.usun-smoke.test).
        case blocking
        /// Load `url`, then import the fake Arc install in USUN_SMOKE_IMPORT_ROOT (built by
        /// scripts/make-import-fixture.py). Its Space must become a new profile with its
        /// tabs, bookmark, history entry and decrypted cookie (in that profile only); pass
        /// when the window shows that profile and its pinned tab's title is `expectedTitle`.
        case importBrowser = "import"
        /// Run on the data folder of an import run: the window comes back on the imported
        /// profile with its favorite, its Pinned folders (the inner one closed, as the import
        /// run left it) and the saved site icon of a tab that hasn't loaded; pass when the
        /// selected favorite's title is `expectedTitle`.
        case importCheck = "import-check"
        /// Load `url` (title "Usun Smoke OK"); run the pick bar's lifecycle (cancel leaves no
        /// pane or split, a picked tab makes a split of two, a ⌘T bar cancels the pane), then
        /// split right (⌘D) and pick tab-two.html for the new pane; pass when both panes have
        /// loaded (tab-two's title is `expectedTitle`) as one split of two panes, tab-two
        /// focused. Saved on quit.
        case splitViewWrite = "split-view-write"
        /// Run on the data of a split-view-write run: the split comes back (row of smoke.html
        /// and tab-two.html, tab-two focused and loaded, its neighbour loaded too); closing
        /// the focused pane ends the split, leaving smoke.html a normal tab; pass then.
        case splitViewCheck = "split-view-check"
        /// Load `url`, then open tab-two.html in 19 more tabs, each selected so it loads;
        /// pass when all 20 have finished loading (`elapsedMs` is the time for all of them).
        case bench
        /// Benchmark of switching: 20 loaded tabs in each of two profiles, then tab switches
        /// and profile switches, each timed by the window's frames (the longest frame is the
        /// stutter). Logs "Usun bench:" lines; passes once measured.
        case benchSwitch = "bench-switch"
        /// Profile swipe, step by step as a trackpad sends it: three profiles (the next one
        /// held by the window, the one after only a still copy), a swipe to each, with
        /// pictures of the window along the way (USUN_SNAPSHOT_DIR) and the frames timed.
        case benchSwipe = "bench-swipe"
        /// Benchmark of the Library and sidebar folders: 30 pinned tabs in 3 folders, the
        /// Library over USUN_DOWNLOADS_DIR; times opening and closing the Library, scrolling
        /// its Downloads list and toggling a folder. Logs "Usun bench:" lines.
        case benchLibrary = "bench-library"
        /// Benchmark of resizing: 30 pinned tabs in the sidebar and smoke.html shown; the
        /// window's width is dragged in and out, then the sidebar's edge, 8 pt every 16 ms
        /// as a pointer does. Logs "Usun bench:" lines: each step's call (layout and drawing)
        /// and the frames.
        case benchResize = "bench-resize"
        /// Sleeping tabs: media.html (playing sound), tab-two.html, a pinned tab-two.html and
        /// one kept awake open in the background of smoke.html; 16 minutes later tab-two.html
        /// and the pinned one sleep (their pages close, their rows stay), media.html and the
        /// one kept awake stay; selecting tab-two.html loads it again: pass.
        case sleep
        /// Task Manager: frozen.html (an endless loop) opens in the background of
        /// smoke.html; it shows in the Task Manager with its memory, End Process ends it
        /// (the tab shows as crashed) and the browser goes on: tab-two.html loads: pass.
        case taskManager = "task-manager"
        /// History page: smoke.html, then tab-two.html in the background; ⌘Y opens a
        /// chrome://history tab drawn by Usun with both pages (a second ⌘Y selects it
        /// again), its search finds tab-two.html, ✕ forgets it, a row opens smoke.html in
        /// the tab and Back returns to the History page; tab-two.html selected: pass.
        case history
        /// Settings: ⌘, is Settings… and ⇧⌘, Edit Profile…; ⌘, opens the Settings window, its
        /// Advanced page opens chrome://version in a tab of the browser window, Esc closes
        /// it; that tab closes and smoke.html is selected again: pass.
        case settings
        /// Automatic picture-in-picture: pip.html plays a video with sound; leaving its
        /// tab sends the video to a resizable picture-in-picture window listed in the
        /// sidebar, coming back brings it back, the row's close button closes and pauses
        /// it; back on pip.html: pass.
        case pip
        /// Downloads: download.html downloads usun-download.txt, then the runner downloads the
        /// fixture of the same name (USUN_DOWNLOADS_DIR is the downloads folder); pass when
        /// both arrive complete, the second as
        /// "usun-download (1).txt", and the Library's folder list shows both.
        case download
        /// Default browser: the app declares http, https and web pages; a link sent as other
        /// apps send it (an Apple event) opens tab-two.html in a new tab, a chrome:// one
        /// doesn't; the question shows once and Not Now closes it. Never changes the Mac's setting.
        case defaultBrowser = "default-browser"
        /// New version notice: made-up GitHub answers (nothing is sent) of this version, no
        /// release and a far newer one; only the last shows a notice, and closing it lasts.
        case updateNotice = "update-notice"
        /// Downloads that don't finish (scripts/slow-download.py): cancelled while running and
        /// while paused, and failed then removed, each leaves the list, no file, and nothing
        /// "running" for the question on quit; one whose tab was closed fails, and Retry gets it.
        case downloadCancel = "download-cancel"
        /// The window's frame: a double-click on the strip above the page resizes the window as
        /// one on a title bar does, a second one puts it back, one on the page does nothing;
        /// in full screen the sidebar's top row leaves no gap for the traffic lights.
        case windowFrame = "window-frame"
        /// Several windows: ⌘N's window shows the same favorites, pinned links and folders and
        /// one new tab; changes go both ways, are saved also while the main window is closed,
        /// and never close a page open in another window.
        case newWindow = "new-window"
        /// A tab dropped outside the windows moves to a new one with its live page (move.html
        /// doesn't load again); a cancelled drag moves nothing; pinned tabs stay in both
        /// windows; quitting puts Today tabs back. A tab dropped on each edge of a page splits it.
        case tabToWindow = "tab-to-window"
        /// Find in Page: ⌘F, typing, next and previous (it wraps), no results, Esc; the bar
        /// belongs to its tab and closes on another page.
        case find
        /// Incognito windows, from `url` on a local web server: incognito.html doesn't see the
        /// Profile's cookie, and what it stores is seen by a second incognito window, never by
        /// the Profile, and by no window once both have closed. No password is offered to be
        /// saved, a download has no "Where from", a crash is logged without its site, and a
        /// link from another app opens in the normal window.
        case incognito
        /// The start page's field, typed in letter by letter: the best match is filled in and
        /// selected, Delete takes it away, a paste isn't completed, Tab keeps it, Return opens it.
        case searchField = "search-field"
        /// menu.html right-clicked on a link, an image, a word and the page: the menu's items
        /// (it isn't shown); a link opens in a new window and in split view.
        case pageMenu = "page-menu"
        /// The hover list above the Library button: its Copy, Show in Finder and Move to Trash
        /// buttons are clicked on a file in the test's downloads folder (stand-ins do the rest).
        case downloadList = "download-list"
        /// external.html goes to a macappstore:// address by itself, twice, and by links: each
        /// asks "Open App Store?" over the page (no error page), a refused site only again
        /// after a click. Nothing is really opened.
        case externalLink = "external-link"
        /// Screenshots: screenshot.html (coloured bands, a sticky header, scrolled down) is
        /// captured as it shows, by dragging an area and as a full page (also zoomed in and
        /// with DevTools open); the files in USUN_DOWNLOADS_DIR must have the right sizes and
        /// colours; Esc and going elsewhere cancel, and the start page can't be captured.
        case screenshot
        /// Memory benchmark: opens each of USUN_BENCH_URLS (comma-separated; `url` first), each
        /// shown so it loads, then logs the browser's memory ("Usun bench memory: loaded"),
        /// relieves critical memory pressure (every background tab sleeps) and logs it again
        /// ("relieved"); passes once measured.
        case benchMemory = "bench-memory"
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
    }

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
    public let scenario: Scenario
    /// Seconds to stay open after writing the result (USUN_SMOKE_HOLD, default 0).
    public let hold: TimeInterval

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
        guard let scenario = Scenario(rawValue: environment["USUN_SMOKE_SCENARIO"] ?? "page") else {
            return nil
        }
        self.scenario = scenario
        self.hold = environment["USUN_SMOKE_HOLD"].flatMap(TimeInterval.init)
            .flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0
    }

    public func write(_ result: Result) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(result).write(to: output, options: .atomic)
    }
}
