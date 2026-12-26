import AppKit
import Combine
import UsunCore

/// Runs one smoke scenario (see SmokeConfig.Scenario), writes the result, then quits.
/// It polls every 0.1 s: profile switches replace the WindowState it would observe.
final class SmokeRunner {
    /// True when this launch is an automated smoke run (USUN_SMOKE_* set). Such a run stays
    /// in the background: it never activates the app, so it never takes the screen or the
    /// keyboard from whoever is working on this Mac.
    static let isConfigured = SmokeConfig(environment: ProcessInfo.processInfo.environment) != nil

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
    private var openedDevTools = false
    /// devtools-dock: the step it is on, and the DevTools view seen first (every move must
    /// keep the same DevTools browser, never reopen it).
    private var dockStep = 0
    /// passwords: when the current step began.
    private var stepStarted = Date()
    private weak var firstDevToolsView: NSView?
    /// devtools: the tab it inspects first, and the second tab's DevTools.
    private var firstTabID: String?
    private weak var secondTab: UBTab?
    private weak var secondDevToolsView: NSView?
    /// nil until the cookie check has run: "ok" or what went wrong.
    private var cookieResult: String?
    /// import: the controller while it runs, then the new profile's id once every check
    /// has passed.
    private var importController: ImportController?
    private var importedProfileID: String?
    /// profiles-check: the Profile menu's checks have started.
    private var checkedMemory = false
    private var startedSwitchBench = false
    private var startedSleep = false
    private var checkedSleep = false  // slept as expected: the reload passes
    private var startedPiP = false
    private var startedDownload = false
    private var startedMemoryBench = false
    private var pipSink: AnyCancellable?
    private var startedTaskManager = false
    private var startedSettings = false
    private var startedHistory = false
    private var checkedHistory = false
    private var endedFrozenTab = false  // ended as expected: tab-two.html loading passes
    private var frameMonitor: FrameMonitor?
    private var startedProfileMenu = false
    /// session-write: the folder deletion asked for during a sheet has started.
    private var startedFolderDeletion = false
    /// split-view-write / split-view-check: the split steps have started.
    private var startedSplit = false
    /// split-view-write: the pick bar's lifecycle has run through.
    private var splitLifecycleDone = false

    init(config: SmokeConfig, session: WindowSession, window: NSWindow?) {
        self.config = config
        self.session = session
        self.window = window
    }

    func start() {
        if config.scenario == .sessionCheck, let problem = restoredSessionProblem() {
            return fail(problem)
        }
        if config.scenario == .importCheck, let problem = restoredImportProblem() {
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
        case .page:
            if title == config.expectedTitle, !checkedMemory {
                checkedMemory = true
                checkMemory(selected, deadline: Date().addingTimeInterval(5))
            }
        case .sessionCheck:
            if title == config.expectedTitle { finish(ok: true) }
        case .sessionWrite:
            if !openedSecondTab, title == Self.firstPageTitle {
                openedSecondTab = true
                state.newTab(url: secondPageURL)
            } else if openedSecondTab, title == config.expectedTitle, !startedFolderDeletion {
                if let problem = buildSessionTree() { return fail(problem) }
                startedFolderDeletion = true
                checkFolderDeletionDuringASheet()
            }
        case .profilesWrite:
            if !startedProfiles, onFirstProfile, title == Self.firstPageTitle {
                startedProfiles = true
                startProfilesWrite()
            } else if startedProfiles, !onFirstProfile, title == config.expectedTitle, let cookieResult {
                cookieResult == "ok" ? flushThenFinish() : fail(cookieResult)
            }
        case .profilesCheck:
            if !onFirstProfile, title == config.expectedTitle, let cookieResult, !startedProfileMenu {
                startedProfileMenu = true
                cookieResult == "ok" ? checkProfileMenu() : fail(cookieResult)
            }
        case .devtools:
            checkDevToolsStep(selected, title: title)
        case .devtoolsDock:
            guard let tab = selected.tab else { return }
            checkDockStep(tab, title: title)
        case .devtoolsClose:
            guard let tab = selected.tab else { return }
            checkDevToolsCloseStep(tab, title: title)
        case .extensions:
            checkExtensionsStep(selected, title: title)
        case .permissions:
            checkPermissionsStep(selected, title: title)
        case .passwords:
            checkPasswordsStep(selected, title: title)
        case .sidebarDrag:
            guard title == config.expectedTitle, dockStep == 0, let window else { return }
            dockStep = 1
            Task { @MainActor [self] in
                if let problem = await SidebarDragCheck(state: state, window: window).run() { return fail(problem) }
                finish(ok: true)
            }
        case .commandBar:
            checkCommandBarStep(selected, title: title)
        case .blocking:
            guard title == config.expectedTitle, let tab = selected.tab else { return }
            let count = tab.blockedCount
            count == 3 ? finish(ok: true) : fail("expected 3 blocked requests, counted \(count)")
        case .bench:
            checkBenchStep(selected)
        case .settings:
            if !startedSettings, title == Self.firstPageTitle, selected.url.hasSuffix("/smoke.html") {
                startedSettings = true
                startSettings()
            }
        case .taskManager:
            if !startedTaskManager, title == Self.firstPageTitle, selected.url.hasSuffix("/smoke.html") {
                startedTaskManager = true
                startTaskManager()
            } else if endedFrozenTab, title == config.expectedTitle, selected.url.hasSuffix("/" + Self.secondPageName) {
                MainActor.assumeIsolated { TaskManagerWindowController.shared.window?.close() }
                finish(ok: true)
            }
        case .history:
            if !startedHistory, title == Self.firstPageTitle, selected.url.hasSuffix("/smoke.html") {
                startedHistory = true
                startHistory()
            } else if checkedHistory, title == config.expectedTitle, selected.url.hasSuffix("/" + Self.secondPageName) {
                finish(ok: true)
            }
        case .sleep:
            if !startedSleep, title == Self.firstPageTitle, selected.url.hasSuffix("/smoke.html") {
                startedSleep = true
                startSleep()
            } else if checkedSleep, title == config.expectedTitle, selected.url.hasSuffix("/" + Self.secondPageName),
                      selected.isLoaded, state.list.all.count == 5 {
                finish(ok: true)
            }
        case .pip:
            if !startedPiP, title == "PIP-PLAYING" {
                startedPiP = true
                startPiP(selected)
            } else if title.hasPrefix("PIP-BLOCKED") {
                fail("pip.html could not play: \(title)")
            }
        case .downloadCancel:
            if dockStep == 0, title == config.expectedTitle {
                dockStep = 1
                Task { @MainActor [self] in
                    if let problem = await downloadCancelProblem() { return fail(problem) }
                    finish(ok: true)
                }
            }
        case .newWindow, .tabToWindow, .find, .incognito, .searchField, .pageMenu, .externalLink, .downloadList:
            guard dockStep == 0, title == config.expectedTitle, !selected.isLoading, let window else { return }
            dockStep = 1
            Task { @MainActor [self] in
                let check = WindowsCheck(session: session, window: window)
                let problem = switch config.scenario {
                case .newWindow: await check.newWindow(second: secondPageURL)
                case .find: await FindCheck(session: session, window: window).run(second: secondPageURL)
                case .tabToWindow: await TabToWindowCheck(session: session, window: window).run(page: config.url)
                case .incognito: await check.incognito(url: config.url)
                case .downloadList: await check.downloadList()
                case .externalLink: await check.externalLink()
                case .searchField: await check.searchField(second: secondPageURL)
                default: await check.pageMenu()
                }
                await check.closeExtras()
                if let problem { return fail(problem) }
                finish(ok: true)
            }
        case .windowFrame:
            if dockStep == 0, title == config.expectedTitle {
                dockStep = 1
                Task { @MainActor [self] in
                    if let problem = await windowFrameProblem() { return fail(problem) }
                    finish(ok: true)
                }
            }
        case .updateNotice:
            if dockStep == 0, title == config.expectedTitle {
                dockStep = 1
                Task { @MainActor [self] in
                    if let problem = await updateNoticeProblem() { return fail(problem) }
                    finish(ok: true)
                }
            }
        case .defaultBrowser:
            if dockStep == 0, title == Self.firstPageTitle {
                dockStep = 1
                checkDefaultBrowser()
            }
        case .screenshot:
            if dockStep == 0, title == config.expectedTitle, let window {
                dockStep = 1
                Task { @MainActor [self] in
                    if let problem = await ScreenshotCheck(state: state, window: window).run() { return fail(problem) }
                    finish(ok: true)
                }
            }
        case .benchMemory:
            if !startedMemoryBench, title == config.expectedTitle {
                startedMemoryBench = true
                startMemoryBench()
            }
        case .download:
            // Chromium allows one download a page starts by itself: the second, of a file
            // with the same name, is started as Retry does.
            if !startedDownload, title == config.expectedTitle, let tab = selected.tab {
                startedDownload = true
                tab.startDownload(ofURL: config.url.deletingLastPathComponent()
                    .appendingPathComponent("usun-download.txt").absoluteString)
            }
            checkDownloads(title: title)
        case .benchSwitch:
            if !startedSwitchBench, title == config.expectedTitle {
                startedSwitchBench = true
                startSwitchBench()
            }
        case .benchLibrary:
            if !startedSwitchBench, title == config.expectedTitle {
                startedSwitchBench = true
                startLibraryBench()
            }
        case .benchResize:
            if !startedSwitchBench, title == config.expectedTitle {
                startedSwitchBench = true
                startResizeBench()
            }
        case .benchSwipe:
            if !startedSwitchBench, title == config.expectedTitle {
                startedSwitchBench = true
                startSwipeBench()
            }
        case .importBrowser:
            checkImportStep(selected, title: title, onFirstProfile: onFirstProfile)
        case .splitViewWrite:
            checkSplitWriteStep(title: title)
        case .splitViewCheck:
            checkSplitCheckStep(selected, title: title)
        case .importCheck:
            if selected.id == state.list.favorites.first?.id, title == config.expectedTitle { finish(ok: true) }
        case .welcome, .welcomeFresh:
            checkWelcomeStep(title: title, onFirstProfile: onFirstProfile)
        case .welcomeCheck:
            guard title == Self.firstPageTitle, Date().timeIntervalSince(started) > 2 else { return }
            let flow = (NSApp.delegate as? AppDelegate)?.currentImportFlow
            if flow != nil { return fail("the welcome came back after it was finished") }
            if WelcomeState.isPending(in: session.profiles.store) { return fail("the welcome is still pending") }
            finish(ok: true)
        }
    }

    /// split-view-write: the pick bar's lifecycle on the first page, then ⌘D and a pick of
    /// tab-two.html, and wait for both panes.
    private func checkSplitWriteStep(title: String) {
        if !startedSplit, title == Self.firstPageTitle {
            startedSplit = true
            if let problem = pickBarLifecycleProblem() { return fail(problem) }
            return  // the picked pane's tab closes meanwhile
        }
        if startedSplit, !splitLifecycleDone, title == Self.firstPageTitle {
            // The tab closed (its browser closes asynchronously): first alone again.
            guard state.list.all.count == 1 else { return }
            splitLifecycleDone = true
            if let problem = pickBarCancelledByCommandBarProblem() { return fail(problem) }
            state.beginSplit(.right)
            guard state.pendingPane != nil else { return fail("⌘D made no empty pane") }
            state.fillPendingPane(withURL: secondPageURL)
            return
        }
        // Not before the lifecycle is done: its picked tab (also "Usun Tab Two") is still
        // selected in its split for a moment after it was closed, until its browser goes.
        guard startedSplit, splitLifecycleDone, title == config.expectedTitle else { return }
        guard let split = state.shownLayout, split.paneCount == 2,
              case .split(.row, _, _) = split else {
            return fail("expected a row of 2 panes, got \(String(describing: state.shownLayout))")
        }
        guard let first = state.list.all.first(where: { $0.url.hasSuffix("smoke.html") }),
              state.model(first.id)?.tab?.title == Self.firstPageTitle else { return }  // wait for the left pane
        flushThenFinish()
    }

    /// The pick bar's three ways out, each starting from the lone first tab: Esc (the bar
    /// closes) leaves no pane and no split; a picked tab makes a split of two; a ⌘T bar
    /// opened meanwhile takes the empty pane away. Leaves the first tab alone and selected.
    private func pickBarLifecycleProblem() -> String? {
        guard let controller = window?.windowController as? BrowserWindowController,
              let firstID = state.selectedID else { return "no browser window controller" }
        // Esc.
        state.beginSplit(.right)
        guard state.pendingPane != nil, controller.commandBar?.model.mode == .pickForPane else {
            return "⌘D made no pick bar with an empty pane"
        }
        controller.commandBar?.close()
        guard state.pendingPane == nil, state.list.splits.isEmpty else { return "Esc left a pane or a split" }
        // A picked tab.
        guard let other = state.newTab(url: secondPageURL, after: firstID, select: false) else { return "no second tab" }
        state.beginSplit(.right)
        guard state.pendingPane != nil else { return "⌘D (second time) made no empty pane" }
        state.fillPendingPane(withTab: other.id)
        controller.commandBar?.close()
        guard state.pendingPane == nil, state.list.splits.count == 1,
              state.list.split(containing: firstID)?.layout.paneCount == 2,
              state.list.split(containing: other.id)?.layout.paneCount == 2 else {
            return "picking a tab made no split of two: \(state.list.splits.map(\.layout))"
        }
        // Closing the focused pane ends the split (the browser closes later) and selects the
        // first tab again.
        state.closeTab(other.id)
        return nil
    }

    /// The lifecycle's last way out, on the lone first tab again: ⌘T's bar opened while the
    /// pick bar waits takes the empty pane away.
    private func pickBarCancelledByCommandBarProblem() -> String? {
        guard let controller = window?.windowController as? BrowserWindowController else {
            return "no browser window controller"
        }
        guard state.list.splits.isEmpty, state.selectedID == state.list.all.first?.id else {
            return "closing the picked pane left \(state.list.splits.count) split(s)"
        }
        state.beginSplit(.right)
        guard state.pendingPane != nil else { return "⌘D (third time) made no empty pane" }
        controller.showCommandBar(.newTab)
        defer { controller.commandBar?.close() }
        guard state.pendingPane == nil, state.list.splits.isEmpty else { return "⌘T's bar left the empty pane" }
        return nil
    }

    /// split-view-check: the split is restored with its focus; closing the focused pane ends it.
    private func checkSplitCheckStep(_ selected: TabViewModel, title: String) {
        guard title == config.expectedTitle, !startedSplit else { return }
        startedSplit = true
        guard let split = state.list.split(containing: selected.id) else { return fail("the split was not restored") }
        guard split.layout.paneCount == 2, split.focusedTabID == selected.id else {
            return fail("restored split: \(split.layout.tabIDs), focus \(split.focusedTabID ?? "none")")
        }
        guard let other = split.layout.tabIDs.first(where: { $0 != selected.id }),
              state.model(other)?.isLoaded == true else { return fail("the other pane was not loaded") }
        state.closeTab(selected.id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            if !self.state.list.splits.isEmpty { return self.fail("⌘W did not end the split") }
            if self.state.list.all.count != 1 { return self.fail("expected one tab left, got \(self.state.list.all.count)") }
            self.finish(ok: true)
        }
    }

    /// command-bar: another profile's tab shows that profile's icon as the Profile bar
    /// does: its emoji, its SF Symbol (never "symbol:…" as text), or its name's first letter.
    private func commandBarIconProblem() -> String? {
        let record = { (icon: String) in ProfileRecord(id: "p-00000cmd", name: "work", icon: icon, color: "#6366ff", position: 9) }
        let shown = ["💼", "symbol:star.fill", ""].map { icon -> String in
            switch CommandBarModel.icon(of: record(icon)) {
            case .emoji(let text): return "emoji " + text
            case .symbol(let name): return "symbol " + name
            case .favicon: return "favicon"
            }
        }
        let expected = ["emoji 💼", "symbol star.fill", "emoji W"]
        return shown == expected ? nil : "other profiles' icons show as \(shown), not \(expected)"
    }

    /// devtools: DevTools open docked right of the page without adding a tab. They leave
    /// the window with their tab: a second tab shows instead (and gets DevTools of its own),
    /// and they come back when their tab is selected again. Closing the second tab closes
    /// its DevTools. The app then quits with the first tab's DevTools docked.
    private func checkDevToolsStep(_ selected: TabViewModel, title: String) {
        guard let tab = selected.tab else { return }
        switch dockStep {
        case 0:
            guard title == config.expectedTitle else { return }
            firstTabID = selected.id
            tab.showDevTools()
        case 1:
            guard dockedProblem(tab, side: .right) == nil else { return }
            guard state.list.all.count == 1 else { return fail("opening DevTools added a tab") }
            firstDevToolsView = tab.dockedDevToolsView
            state.newTab(url: secondPageURL)
        case 2:
            guard selected.id != firstTabID, title == "Usun Tab Two" else { return }
            guard firstDevToolsView?.window == nil else { return fail("DevTools stayed with another tab shown") }
            secondTab = tab
            tab.showDevTools()
        case 3:
            guard dockedProblem(tab, side: .right) == nil, tab.dockedDevToolsView !== firstDevToolsView else { return }
            secondDevToolsView = tab.dockedDevToolsView
            if let firstTabID { state.select(firstTabID) }
        case 4:
            guard selected.id == firstTabID, dockedProblem(tab, side: .right) == nil else { return }
            guard tab.dockedDevToolsView === firstDevToolsView else { return fail("the first tab's DevTools were reopened") }
            guard secondDevToolsView?.window == nil else { return fail("the second tab's DevTools stayed in the window") }
            if let id = state.list.all.map(\.id).first(where: { $0 != firstTabID }) { state.closeTab(id) }
        case 5:
            // Closing a tab closes its DevTools (the view goes when the browser has closed).
            guard state.list.all.count == 1, secondTab?.hasDevTools != true, secondDevToolsView?.superview == nil,
                  dockedProblem(tab, side: .right) == nil else { return }
            finish(ok: true)  // quits with DevTools docked
            return
        default:
            return
        }
        NSLog("Usun smoke: devtools step \(dockStep) done")
        dockStep += 1
    }

    /// devtools-dock: docked right, then DevTools' own Dock side picks bottom, ⌥⇧⌘D puts it
    /// in a separate window, its Dock side docks it left, and the menu's Open in Separate
    /// Window undocks it again; the app then quits with that window open. Each move must
    /// be remembered as the app's choice.
    private func checkDockStep(_ tab: UBTab, title: String) {
        let remembered = DevToolsSettings.shared.layout.dock
        // Every move keeps the same DevTools browser (its view), never reopens it.
        if let first = firstDevToolsView, tab.dockedDevToolsView ?? tab.devToolsWindow?.contentView?.subviews.first !== first {
            return fail("DevTools were reopened")
        }
        switch dockStep {
        case 0:
            guard title == config.expectedTitle else { return }
            tab.showDevTools()
        case 1:
            guard dockedProblem(tab, side: .right) == nil else { return }
            firstDevToolsView = tab.dockedDevToolsView
            tab.chooseDevToolsDock(inFrontend: .bottom)
        case 2:
            guard dockedProblem(tab, side: .bottom) == nil, remembered == .bottom else { return }
            BrowserWindowController.toggleDock(of: tab)  // ⌥⇧⌘D
        case 3:
            guard undockedProblem(tab) == nil, remembered == .undocked else { return }
            tab.chooseDevToolsDock(inFrontend: .left)
        case 4:
            guard dockedProblem(tab, side: .left) == nil, remembered == .left else { return }
            DevToolsSettings.shared.choose(.undocked)  // Open in Separate Window
            tab.moveDevTools(to: .undocked)
        case 5:
            guard undockedProblem(tab) == nil else { return }
            finish(ok: true)  // quits with the DevTools window open
            return
        default:
            return
        }
        NSLog("Usun smoke: devtools-dock step \(dockStep) done")
        dockStep += 1
    }

    /// devtools-close: DevTools open docked and close with their own ✕, open again and close
    /// with ⌥⌘I, then open in a separate window that its red button closes. Each time the
    /// page gets the whole tab back and the tab stays.
    private func checkDevToolsCloseStep(_ tab: UBTab, title: String) {
        guard let controller = window?.windowController as? BrowserWindowController else {
            return fail("no browser window controller")
        }
        switch dockStep {
        case 0:
            guard title == config.expectedTitle else { return }
            controller.usunToggleDevTools(nil)
        case 1:
            guard dockedProblem(tab, side: .right) == nil else { return }
            firstDevToolsView = tab.dockedDevToolsView
            tab.clickDevToolsCloseButton()
        case 2:
            guard devToolsClosed(tab) else { return }
            controller.usunToggleDevTools(nil)
        case 3:
            guard dockedProblem(tab, side: .right) == nil else { return }
            firstDevToolsView = tab.dockedDevToolsView
            controller.usunToggleDevTools(nil)
        case 4:
            guard devToolsClosed(tab) else { return }
            DevToolsSettings.shared.choose(.undocked)
            controller.usunToggleDevTools(nil)
        case 5:
            guard undockedProblem(tab) == nil else { return }
            firstDevToolsView = tab.devToolsWindow?.contentView?.subviews.first
            tab.devToolsWindow?.performClose(nil)
        case 6:
            guard devToolsClosed(tab) else { return }
            guard state.list.all.count == 1 else { return fail("closing DevTools changed the tabs") }
            finish(ok: true)
            return
        default:
            return
        }
        NSLog("Usun smoke: devtools-close step \(dockStep) done")
        dockStep += 1
    }

    /// extensions: see SmokeConfig.Scenario.extensions.
    private func checkExtensionsStep(_ selected: TabViewModel, title: String) {
        let extensions = ExtensionController.shared
        switch dockStep {
        case 0:
            guard title == config.expectedTitle else { return }
            // Newer than the shown tab, and never shown: not the active one.
            state.newTab(url: secondPageURL, select: false)
            stepStarted = Date()
        case 1:
            guard Date().timeIntervalSince(stepStarted) > 1.5 else { return }
            let found = extensions.installed(in: state.profile)
            guard found.map(\.name) == ["Usun Smoke Extension"], let item = found.first, item.isEnabled else {
                return fail("installed: \(found.map(\.name))")
            }
            extensions.open(item, over: selected, context: state.profile)
            guard extensions.popup != nil else { return fail("no popup opened") }
        case 2:
            guard let popup = extensions.popup else { return fail("the popup closed early") }
            let answer = popup.popup.title
            if answer.hasPrefix("FAILED") { return fail(answer) }
            guard answer.contains(" | ") else { return }
            let expected = "1 \(config.expectedTitle) | \(config.expectedTitle) | \(config.expectedTitle)/1 | 2 0 true"
            guard answer == expected else { return fail("the popup saw: \(answer)") }
            guard popup.frame.size == NSSize(width: 280, height: 210) else {
                if Date().timeIntervalSince(stepStarted) > 6 { fail("the popup's size is \(popup.frame.size)") }
                return
            }
        case 3:  // openOptionsPage: a new Usun tab
            guard title == "Options", InstalledExtension.id(of: selected.url) != nil else { return }
            guard extensions.popup == nil else { return fail("the popup stayed open") }
            extensions.showManager(state.profile, profileID: state.profileRecord.id)
        case 4:
            guard UBExtensionWindow.openTitles == ["Extensions"] else { return }
            guard let first = state.list.today.first(where: { $0.url == config.url.absoluteString }) else { return fail("the first tab is gone") }
            state.select(first.id)
        case 5:  // a window Chrome opens by itself: its page becomes a tab here
            guard title == config.expectedTitle else { return }
            stepStarted = Date()
            UBExtensionWindow.smokeOpenStray(secondPageURL.absoluteString + "?welcome", profile: state.profile)
        case 6:
            if Date().timeIntervalSince(stepStarted) > 0.5,
               NSApp.windows.contains(where: { $0.isVisible && $0.className == "BrowserNativeWidgetWindow" }) {
                return fail("a window of Chrome's is on screen")
            }
            guard selected.url.hasSuffix("?welcome"), Date().timeIntervalSince(stepStarted) > 1 else { return }
            finish(ok: true)
            return
        default:
            return
        }
        NSLog("Usun smoke: extensions step \(dockStep) done")
        dockStep += 1
    }

    /// permissions: see SmokeConfig.Scenario.permissions. Nothing reaches macOS: neither its
    /// Notification Center nor its camera question.
    private func checkPermissionsStep(_ selected: TabViewModel, title: String) {
        let permissions = PermissionController.shared
        let sent = SiteNotifications.shared
        guard let origin = LoginOrigin.of(config.url.absoluteString) else { return fail("no web address") }
        let first = firstTabID.flatMap { state.model($0) } ?? selected
        let page = first.tab?.title ?? ""
        let profileID = first.record.profileID
        func asks(_ kinds: [SitePermission]) -> Bool {
            permissions.question.map { $0.origin == origin && $0.kinds == kinds } ?? false
        }
        switch dockStep {
        case 0:  // it asks, and is told
            guard asks([.notifications]) else { return }
            firstTabID = selected.id
            guard page == "ASKING", sent.smokeShown.isEmpty else { return fail("the page went on without an answer: \(page)") }
            guard selected.connection == .notSecure else { return fail("http counts as connection \(selected.connection.rawValue)") }
            permissions.answer(true)
        case 1:  // its two notifications: the second replaced the first (same tag)
            guard page == "SHOWN" else { return }
            guard sent.smokeShown.map(\.title) == ["Second"], sent.smokeShown[0].body == "Hello" else {
                return fail("shown: \(sent.smokeShown.map(\.title))")
            }
            state.newTab(url: secondPageURL)
        case 2:  // idle in the background, it stays awake; the click brings it back
            guard title == config.expectedTitle, selected.id != first.id else { return }
            dockStep = -1
            state.sleepIdleTabs(at: Date().addingTimeInterval(16 * 60)) { [weak self] in
                guard let self else { return }
                guard first.isLoaded else { return self.fail("a tab that may notify went to sleep") }
                sent.smokeClick(sent.smokeShown[0].id)
                self.dockStep = 3
            }
            return
        case 3:
            guard page == "CLICKED" else { return }
            guard selected.id == first.id else { return fail("the click did not show the tab") }
            first.tab?.loadURL(origin + "/permissions.html?camera")
        case 4:  // the camera: Block, then (as if changed in Settings) Allow
            guard asks([.camera]) else { return }
            permissions.answer(false)
        case 5:
            guard page == "CAMERA NotAllowedError" else { return }
            permissions.set(true, .camera, origin: origin, profileID: profileID)
            first.tab?.reload()
        case 6:
            guard page == "CAMERA OK" else { return }
            permissions.set(false, .notifications, origin: origin, profileID: profileID)
            first.tab?.loadURL(origin + "/permissions.html")
        case 7:  // blocked: told so without a question
            guard page == "PERMISSION denied" else { return }
            guard permissions.question == nil else { return fail("a blocked site asked again") }
            permissions.set(nil, .notifications, origin: origin, profileID: profileID)
            first.tab?.loadURL(origin + "/permissions.html?data")
        case 8:
            guard page == "DATA KEPT" else { return }
            dockStep = -1
            SiteData.delete(model: first, context: state.profile) { [weak self] in
                // The storage part answers nobody: a moment for it.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    first.tab?.loadURL(origin + "/permissions.html?check")
                    self?.dockStep = 9
                }
            }
            return
        case 9:
            guard page.hasPrefix("DATA"), page != "DATA KEPT" else { return }
            guard page == "DATA GONE" else { return fail("site data left: \(page)") }
            first.tab?.loadURL(origin + "/permissions.html")
        case 10:  // back to Ask
            guard asks([.notifications]) else { return }
            permissions.answer(nil)
            finish(ok: true)
            return
        default:
            return
        }
        NSLog("Usun smoke: permissions step \(dockStep) done")
        dockStep += 1
    }

    /// passwords: see SmokeConfig.Scenario.passwords. The logins are made up and sealed with
    /// a fixed key: a smoke run never touches the Keychain.
    private func checkPasswordsStep(_ selected: TabViewModel, title: String) {
        guard let tab = selected.tab else { return }
        let passwords = PasswordController.shared
        guard let store = passwords.store, let origin = LoginOrigin.of(config.url.absoluteString) else {
            return fail("the passwords are not set up")
        }
        let profileID = selected.record.profileID
        let saved = (try? store.logins(profileID: profileID)) ?? []
        func open(_ page: String, host: String? = nil) {
            var target = URLComponents(string: origin + "/" + page)
            if let host { target?.host = host }
            tab.loadURL(target?.string ?? "")
            stepStarted = Date()
        }
        switch dockStep {
        case 0:  // logged in: Save password?
            guard title == "LOGIN DONE", let prompt = passwords.prompt else { return }
            guard !prompt.isUpdate, prompt.login.origin == origin, prompt.login.username == "ann@usun.test", saved.isEmpty else {
                return fail("the login was offered as \(prompt.login.origin) \(prompt.login.username)")
            }
            passwords.answerPrompt(.save)
            open("login.html")
        case 1:  // offered under the focused field, filled once picked
            guard title == "LOGIN READY" else { return }
            // The run stays in the background, where a page gets no focus events: click the field.
            if passwords.pickerLogins.isEmpty { return tab.clickPage(at: NSPoint(x: 40, y: 20)) }
            guard let login = passwords.pickerLogins.first else { return }
            guard passwords.pickerLogins == saved, saved.count == 1 else { return fail("the picker shows other logins") }
            passwords.pick(login)
            stepStarted = Date()
        case 2:
            guard title == "LOGIN FILLED" else { return }
            open("login.html", host: "127.0.0.1")
        case 3:  // another site: nothing offered, and a fill meant for the first one refused
            if title == "LOGIN READY" { tab.clickPage(at: NSPoint(x: 40, y: 20)) }
            guard passwords.pickerLogins.isEmpty else { return fail("a login was offered to another site") }
            guard title == "LOGIN READY", tab.url.contains("127.0.0.1"), Date().timeIntervalSince(stepStarted) > 2 else { return }
            tab.fillLogin(withUsername: "ann@usun.test", password: "smoke-one", origin: origin, frameID: tab.mainFrameID)
            stepStarted = Date()
        case 4:
            guard title == "LOGIN READY" else { return fail("another site was filled: \(title)") }
            guard Date().timeIntervalSince(stepStarted) > 1 else { return }
            // The same call for the site itself works: the refusal above was the origin's doing.
            tab.fillLogin(withUsername: "ann@usun.test", password: "smoke-one", origin: LoginOrigin.of(tab.url) ?? "",
                          frameID: tab.mainFrameID)
        case 5:
            guard title == "LOGIN FILLED" else { return }
            open("login.html?send=smoke-one")
        case 6:  // the same login again: nothing to ask
            guard passwords.prompt == nil else { return fail("a login already saved was offered again") }
            guard title == "LOGIN DONE", Date().timeIntervalSince(stepStarted) > 3 else { return }
            open("login.html?send=smoke-two&away")
        case 7:  // a new password: Update password?
            guard title == "LOGIN DONE", let prompt = passwords.prompt else { return }
            guard prompt.isUpdate, prompt.login.origin == origin, tab.url.contains("127.0.0.1") else {
                return fail("the changed password was offered as a new login, or for the site it ended on")
            }
            passwords.answerPrompt(.save)
            let after = (try? store.logins(profileID: profileID)) ?? []
            guard after.count == 1, let login = after.first, (try? store.password(of: login.id)) == "smoke-two" else {
                return fail("the changed password was not saved over the old one")
            }
            finish(ok: true)
            return
        default:
            return
        }
        NSLog("Usun smoke: passwords step \(dockStep) done")
        dockStep += 1
    }

    /// DevTools are gone (browser, view and window) and the page fills the tab's area.
    private func devToolsClosed(_ tab: UBTab) -> Bool {
        guard !tab.hasDevTools, tab.dockedDevToolsView == nil, tab.devToolsWindow == nil,
              firstDevToolsView?.window == nil, let area = tab.view.superview else { return false }
        return tab.view.frame == area.bounds
    }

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
            // Only once it has loaded: its title reaches the history at the end of the load
            // (smoke.html sets it while loading), and leaving earlier would never save it.
            guard title == config.expectedTitle, !selected.isLoading else { return }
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
            // The run stays in the background, so the bar is shown but never key.
            guard bar.isShown else { return }
            // The key bar takes real keystrokes: something typed on this Mac during the run
            // would change the query ("smoke=" was seen). Set it again in the same turn as
            // the check and the choice, so nothing can come in between.
            bar.model.query = "smoke"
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
            if let problem = commandBarIconProblem() { return fail(problem) }
            finish(ok: true)
            return
        default:
            return
        }
        NSLog("Usun smoke: command-bar step \(dockStep) done")
        dockStep += 1
    }

    /// Why `tab`'s DevTools are not (yet) docked on `side` of the page inside the window,
    /// loaded and connected, in the tab's profile; nil when they are. Docked as in Chrome:
    /// DevTools fill the tab's area and the page lies above them, exactly in the room they
    /// left for it (so no empty band shows), with DevTools' panels on `side`.
    private func dockedProblem(_ tab: UBTab, side: DevToolsDock) -> String? {
        guard tab.hasDevTools else { return "DevTools are not open" }
        guard DevToolsDock(tab.devToolsDock) == side else { return "DevTools are not docked \(side)" }
        guard let view = tab.dockedDevToolsView else { return "no docked DevTools view" }
        guard tab.devToolsWindow == nil else { return "a DevTools window is open while docked" }
        guard view.window === window, !view.isHiddenOrHasHiddenAncestor else { return "the DevTools view is not in the window" }
        guard let area = view.superview, area.bounds.width > 100, area.bounds.height > 100, view.frame == area.bounds else {
            return "the DevTools view \(view.frame) does not fill the tab's area"
        }
        guard let browser = view.subviews.first, browser.frame == view.bounds else {
            return "the DevTools browser view is missing or does not fill its view"
        }
        let page = tab.view
        guard page.superview === area, let pageIndex = area.subviews.firstIndex(of: page),
              let viewIndex = area.subviews.firstIndex(of: view), pageIndex > viewIndex else {
            return "the page is not above DevTools"
        }
        // The room DevTools left for the page (top-left origin), in the area's coordinates.
        let room = tab.devToolsInspectedPageBounds
        guard !room.isEmpty else { return "DevTools have not said where the page goes" }
        let expected = NSRect(x: room.minX, y: area.bounds.height - room.maxY, width: room.width, height: room.height)
        guard page.frame == expected else {
            return "the page \(page.frame) is not where DevTools left room for it \(expected)"
        }
        guard page.frame.width > 100, page.frame.height > 100, view.frame.contains(page.frame) else {
            return "the page \(page.frame) is too small or outside DevTools \(view.frame)"
        }
        // The page's own browser follows its view (the page's real viewport).
        guard let pageBrowser = page.subviews.first, pageBrowser.frame == page.bounds else {
            return "the page's browser view does not fill the page view \(page.bounds)"
        }
        let panels = switch side {
        case .right: view.frame.maxX - page.frame.maxX
        case .left: page.frame.minX - view.frame.minX
        case .bottom, .undocked: page.frame.minY - view.frame.minY
        }
        guard panels > 100 else { return "DevTools' panels are not \(side) of the page \(page.frame) in \(view.frame)" }
        return commonDevToolsProblem(tab)
    }

    /// Why `tab`'s DevTools are not (yet) in their own titled window; nil when they are.
    private func undockedProblem(_ tab: UBTab) -> String? {
        guard tab.hasDevTools else { return "DevTools are not open" }
        guard tab.dockedDevToolsView == nil else { return "DevTools are still docked" }
        guard let devToolsWindow = tab.devToolsWindow, devToolsWindow.isVisible else { return "no DevTools window" }
        guard devToolsWindow.identifier?.rawValue == UBTab.devToolsWindowIdentifier,
              devToolsWindow.title == devToolsTitle else { return "the DevTools window is not set up" }
        guard let content = devToolsWindow.contentView, let view = content.subviews.first,
              view.frame.width > 100, view.frame.height > 100 else { return "the DevTools window is empty" }
        return commonDevToolsProblem(tab)
    }

    private func commonDevToolsProblem(_ tab: UBTab) -> String? {
        guard tab.devToolsIsConnected else { return "DevTools are not connected to the page" }
        guard tab.devToolsSharesProfile else { return "DevTools do not use the tab's profile" }
        return nil
    }

    private var devToolsTitle: String { "DevTools \u{2014} \(config.expectedTitle)" }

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

    // MARK: sleep

    /// sleep: media.html and tab-two.html open (each shown, so it loads), then smoke.html
    /// is shown again; the clock moves 31 minutes on.
    /// frozen.html in the background; the Task Manager lists it, End Process ends it (not
    /// logged as a crash). Then chrome://crash crashes a page: logged, with a report.
    /// The Settings scenario (SmokeConfig.Scenario.settings).
    private func startSettings() {
        func menuItem(_ action: Selector, in menu: NSMenu? = NSApp.mainMenu) -> NSMenuItem? {
            for item in menu?.items ?? [] {
                if item.action == action { return item }
                if let found = menuItem(action, in: item.submenu) { return found }
            }
            return nil
        }
        guard let settingsItem = menuItem(#selector(AppDelegate.usunShowSettings(_:))),
              settingsItem.keyEquivalent == ",", settingsItem.keyEquivalentModifierMask == [.command] else {
            return fail("Settings… is not on ⌘,")
        }
        guard let editItem = menuItem(#selector(AppDelegate.usunEditProfile(_:))),
              editItem.keyEquivalent == ",", editItem.keyEquivalentModifierMask == [.command, .shift] else {
            return fail("Edit Profile… is not on ⇧⌘,")
        }
        let firstID = state.selectedID
        let tabCount = state.list.all.count
        NSApp.sendAction(#selector(AppDelegate.usunShowSettings(_:)), to: nil, from: nil)
        let settings = SettingsWindowController.shared
        waitFor("the Settings window", { settings.window?.isKeyWindow == true }, timeout: 5) {
            settings.model.section = .advanced
            settings.model.actions.openURL("chrome://version")
            self.waitFor("chrome://version in a new tab", {
                self.state.list.all.count == tabCount + 1 && self.state.selected?.url.hasPrefix("chrome://version") == true
            }, timeout: 10) {
                guard settings.window?.isVisible == true else { return self.fail("Settings closed by opening a page") }
                settings.window?.cancelOperation(nil)
                guard settings.window?.isVisible == false else { return self.fail("Esc left Settings open") }
                guard let versionTab = self.state.selectedID, let firstID else { return self.fail("no tabs") }
                self.state.closeTab(versionTab)
                self.state.select(firstID)
                self.waitFor("smoke.html selected again", { self.state.list.all.count == tabCount }, timeout: 10) {
                    self.flushThenFinish()
                }
            }
        }
    }

    /// download-cancel: see SmokeConfig.
    @MainActor
    private func downloadCancelProblem() async -> String? {
        let manager = DownloadManager.shared
        manager.ensureWatching()
        guard let first = state.selected, let tab = first.tab else { return "no tab" }
        func wait(_ condition: () -> Bool) async -> Bool {
            let deadline = Date().addingTimeInterval(8)
            while !condition() {
                guard Date() < deadline else { return false }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return true
        }
        func start(_ name: String, from tab: UBTab) async -> ActiveDownload? {
            tab.startDownload(ofURL: config.url.deletingLastPathComponent().appendingPathComponent(name).absoluteString)
            _ = await wait { manager.active.contains { $0.name == name && $0.receivedBytes > 0 } }
            return manager.active.first { $0.name == name }
        }
        func isGone(_ name: String) async -> String? {
            guard await wait({ manager.active.isEmpty }) else { return "\(name) stayed in the list" }
            guard await wait({ UBDownloads.shared.activeCount == 0 }) else { return "\(name) still counts as running" }
            // An update that was on its way mustn't bring it back.
            try? await Task.sleep(for: .seconds(1.2))
            guard manager.active.isEmpty else { return "\(name) came back" }
            let left = (try? FileManager.default.contentsOfDirectory(atPath: manager.folder.path)) ?? []
            return left.isEmpty ? nil : "\(name) left \(left)"
        }

        guard let running = await start("slow1.bin", from: tab) else { return "slow1.bin didn't start" }
        manager.cancel(running)
        if let problem = await isGone("the cancelled download") { return problem }

        guard let paused = await start("slow2.bin", from: tab) else { return "slow2.bin didn't start" }
        manager.pause(paused)
        guard await wait({ manager.active.first?.isPaused == true }), let paused = manager.active.first else { return "slow2.bin didn't pause" }
        manager.cancel(paused)
        if let problem = await isGone("the paused download") { return problem }

        guard await start("broken.bin", from: tab) != nil else { return "broken.bin didn't start" }
        guard await wait({ manager.active.first?.isFailed == true }), let failed = manager.active.first else {
            return "broken.bin didn't fail: \(manager.active)"
        }
        manager.cancel(failed)
        guard manager.active.isEmpty, UBDownloads.shared.activeCount == 0 else { return "the failed download stayed" }

        // Its tab closes meanwhile: Chromium stops it and says nothing.
        guard let other = state.newTab(url: config.url), await wait({ other.tab?.title == config.expectedTitle }), let from = other.tab,
              await start("short.bin", from: from) != nil else { return "short.bin didn't start" }
        guard UBDownloads.shared.isDownloading(from: from), !UBDownloads.shared.isDownloading(from: tab) else {
            return "the downloading tab isn't known: it could be put to sleep"
        }
        state.closeTab(other.id)
        state.select(first.id)
        guard await wait({ manager.active.first?.isFailed == true }), let stopped = manager.active.first,
              UBDownloads.shared.activeCount == 0 else { return "a download whose tab was closed is stuck: \(manager.active)" }
        // Retry, now from a new tab.
        manager.retry(stopped)
        let file = manager.folder.appendingPathComponent("short.bin")
        guard await wait({ manager.active.isEmpty && FileManager.default.fileExists(atPath: file.path) }) else {
            return "Retry after the tab closed didn't download: \(manager.active)"
        }
        state.select(first.id)
        return nil
    }

    /// window-frame: see SmokeConfig.
    @MainActor
    private func windowFrameProblem() async -> String? {
        guard let window, let controller = window.windowController as? BrowserWindowController else { return "no window" }
        window.setFrame(NSRect(x: 100, y: 100, width: 1000, height: 600), display: true)
        /// A double-click `down` points under the window's top edge, right of the sidebar.
        func doubleClick(down: CGFloat) async {
            // Not as a posted event: macOS moves its place while the window's frame settles.
            _ = controller.doubleClickedFrame(at: NSPoint(x: window.frame.width - 200, y: window.frame.height - down))
            try? await Task.sleep(for: .seconds(0.6))
        }
        // "Minimize" and "None" (System Settings) leave no size to look at.
        if !["Minimize", "None"].contains(TitlebarDoubleClick.action) {
            for down in [CGFloat(1), 6] {
                let before = window.frame
                await doubleClick(down: down)
                guard window.frame.width > before.width else { return "a double-click \(down) pt down left \(window.frame)" }
                await doubleClick(down: down)
                guard window.frame == before else { return "a second one left \(window.frame), not \(before)" }
            }
            let before = window.frame
            await doubleClick(down: 20)
            guard window.frame == before else { return "a double-click on the page resized the window" }
        }
        // Told, not done: real full screen would take the user's screen.
        controller.windowWillEnterFullScreen(Notification(name: NSWindow.willEnterFullScreenNotification))
        if let dir = ProcessInfo.processInfo.environment["USUN_SNAPSHOT_DIR"] {
            try? await Task.sleep(for: .seconds(0.5))
            WindowSnapshot.save(to: "\(dir)/full-screen.png")
        }
        controller.windowWillExitFullScreen(Notification(name: NSWindow.willExitFullScreenNotification))
        return nil
    }

    /// update-notice: see SmokeConfig.
    @MainActor
    private func updateNoticeProblem() async -> String? {
        let updates = UpdateChecker.shared
        func answer(_ version: String) -> Data {
            Data(#"{"tag_name": "v\#(version)", "html_url": "https://github.com/galto4ir/usun-browser/releases/tag/v\#(version)"}"#.utf8)
        }
        updates.receive(answer(updates.currentVersion))
        guard updates.status == .upToDate, updates.notice == nil else { return "this version is announced as new" }
        updates.receive(nil)
        guard updates.status == .failed, updates.notice == nil else { return "no answer made a notice" }
        updates.receive(answer("99.0.0"))
        guard updates.notice?.version.description == "99.0.0" else { return "no notice of a newer version" }
        if let dir = ProcessInfo.processInfo.environment["USUN_SNAPSHOT_DIR"] {
            try? await Task.sleep(for: .seconds(1.1))
            WindowSnapshot.save(to: "\(dir)/update-notice-sweep.png")
            try? await Task.sleep(for: .seconds(1.2))
            WindowSnapshot.save(to: "\(dir)/update-notice.png")
            SidebarWidthSetting.shared.preview(200)
            try? await Task.sleep(for: .seconds(0.4))
            WindowSnapshot.save(to: "\(dir)/update-notice-narrow.png")
        }
        updates.dismissNotice()
        updates.load(from: session.profiles.store)
        updates.receive(answer("99.0.0"))
        guard updates.notice == nil, updates.available != nil else { return "the closed notice came back" }
        if let dir = ProcessInfo.processInfo.environment["USUN_SNAPSHOT_DIR"] {
            try? await Task.sleep(for: .seconds(1))
            WindowSnapshot.save(to: "\(dir)/update-notice-closed.png")
        }
        updates.receive(answer("99.1.0"))
        guard updates.notice != nil else { return "the version after a closed notice is not announced" }
        return nil
    }

    /// default-browser: see SmokeConfig.
    private func checkDefaultBrowser() {
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        guard Set(types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }) == ["http", "https"] else {
            return fail("http and https are not declared")
        }
        /// As Launch Services delivers a clicked link.
        func send(_ url: String) {
            let event = NSAppleEventDescriptor(
                eventClass: AEEventClass(kInternetEventClass), eventID: AEEventID(kAEGetURL),
                targetDescriptor: NSAppleEventDescriptor(processIdentifier: getpid()),
                returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            event.setParam(NSAppleEventDescriptor(string: url), forKeyword: keyDirectObject)
            do { _ = try event.sendEvent(options: .noReply, timeout: 5) } catch { fail("the link was not sent: \(error)") }
        }
        send("chrome://version")
        send(secondPageURL.absoluteString)
        waitFor("the link in a new tab", { self.state.selected?.tab?.title == self.config.expectedTitle }) {
            guard self.state.list.all.count == 2 else { return self.fail("expected 2 tabs: \(self.state.list.all.map(\.url))") }
            MainActor.assumeIsolated {
                guard let delegate = NSApp.delegate as? AppDelegate,
                      let controller = self.window?.windowController as? BrowserWindowController else { return self.fail("no window") }
                delegate.askToBeDefault(on: controller)
                guard let card = controller.defaultBrowserCard else { return self.fail("no question") }
                guard !DefaultBrowserPrompt.isDue(in: self.session.profiles.store) else { return self.fail("it would ask again at once") }
                self.waitFor("the question's size", { card.frame.height > 60 }) {
                    if let dir = ProcessInfo.processInfo.environment["USUN_SNAPSHOT_DIR"] {
                        WindowSnapshot.save(to: "\(dir)/default-browser.png")
                    }
                    card.rootView.close()
                    guard controller.defaultBrowserCard == nil else { return self.fail("Not Now left the question") }
                    self.finish(ok: true)
                }
            }
        }
    }

    private func startTaskManager() {
        let frozenURL = config.url.deletingLastPathComponent().appendingPathComponent("frozen.html")
        guard let frozen = state.newTab(url: frozenURL, select: false) else { return fail("no frozen tab") }
        waitFor("frozen.html to start", { frozen.tab?.title == "FROZEN" && frozen.rendererPID != nil }, timeout: 20) {
            MainActor.assumeIsolated {
                let manager = TaskManagerWindowController.shared
                manager.show()
                self.waitFor("the Task Manager to list frozen.html", {
                    MainActor.assumeIsolated {
                        manager.model.rows.contains { $0.tabs.contains { $0.id == frozen.id } && $0.memory > 0 }
                            && manager.model.rows.allSatisfy { $0.kind == .tabs }
                    }
                }, timeout: 10) {
                    MainActor.assumeIsolated {
                        guard let row = manager.model.rows.first(where: { $0.tabs.contains { $0.id == frozen.id } })
                        else { return self.fail("frozen.html's row went away") }
                        NSLog("Usun smoke: task manager rows %@", manager.model.rows.map {
                            "\($0.kind) \($0.tabs.map(\.title)) \($0.memory / 1_048_576) MB cpu \($0.cpu.map { String(format: "%.0f%%", $0) } ?? "-")"
                        }.joined(separator: "; "))
                        manager.model.endProcess(row)
                    }
                    self.waitFor("frozen.html to end", { frozen.isCrashed }, timeout: 10) {
                        guard frozen.lastCrash == nil else {
                            return self.fail("End Process was taken for a crash: \(String(describing: frozen.lastCrash))")
                        }
                        self.checkPageCrash()
                    }
                }
            }
        }
    }

    /// history: see SmokeConfig.Scenario.history.
    private func startHistory() {
        guard let controller = window?.windowController as? BrowserWindowController,
              let history = state.history else { return fail("no window or history") }
        let profileID = state.profileRecord.id
        guard let two = state.newTab(url: secondPageURL, select: false) else { return fail("no tab-two tab") }
        waitFor("tab-two.html to load", { two.tab?.title == self.config.expectedTitle }, timeout: 20) {
            controller.usunShowHistory(nil)
            guard let historyTab = self.state.selected, InternalPage(url: historyTab.record.url) == .history,
                  historyTab.displayTitle == "History" else {
                return self.fail("⌘Y did not open a History tab: \(self.state.selected?.record.url ?? "none")")
            }
            let tabCount = self.state.list.all.count
            controller.usunShowHistory(nil)
            guard self.state.list.all.count == tabCount, self.state.selectedID == historyTab.id else {
                return self.fail("a second ⌘Y opened another History tab")
            }
            self.waitFor("the History page to list both pages", {
                let urls = controller.historyPage(for: historyTab.id)?.days.flatMap(\.entries).map(\.url) ?? []
                return urls.contains { $0.hasSuffix("/smoke.html") } && urls.contains { $0.hasSuffix("/" + Self.secondPageName) }
            }, timeout: 10) {
              // Give the engine's page time to load and (wrongly) take the keyboard.
              DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                guard let page = controller.historyPage(for: historyTab.id) else { return self.fail("no History page") }
                // Its empty engine page took no keyboard: the search field has it.
                guard let responder = self.window?.firstResponder as? NSView,
                      String(describing: type(of: responder)).contains("HistoryPageView")
                        || responder.isDescendant(of: self.window?.contentView ?? responder)
                        && !String(describing: type(of: responder)).contains("RenderWidgetHostView") else {
                    return self.fail("the History page lost the keyboard to \(String(describing: self.window?.firstResponder))")
                }
                guard (try? history.entry(profileID: profileID, url: InternalPage.history.url)) == nil else {
                    return self.fail("chrome://history went into the history")
                }
                page.query = "two"
                let found = page.days.flatMap(\.entries)
                guard found.count == 1, let entry = found.first, entry.url.hasSuffix("/" + Self.secondPageName) else {
                    return self.fail("searching found \(found.map(\.url))")
                }
                page.delete(entry)
                guard (try? history.entry(profileID: profileID, url: entry.url)) == nil else {
                    return self.fail("✕ did not forget tab-two.html")
                }
                page.query = ""
                guard let smoke = page.days.flatMap(\.entries).first(where: { $0.url.hasSuffix("/smoke.html") }) else {
                    return self.fail("smoke.html left the History page")
                }
                page.open(smoke, newTab: false)
                self.waitFor("the History tab to open smoke.html", {
                    historyTab.tab?.title == Self.firstPageTitle && controller.historyPage(for: historyTab.id) == nil
                }, timeout: 20) {
                    historyTab.tab?.goBack()
                    self.waitFor("Back to the History page", {
                        controller.historyPage(for: historyTab.id) != nil
                    }, timeout: 20) {
                        self.checkedHistory = true
                        self.state.select(two.id)
                    }
                }
              }
            }
        }
    }

    private func checkPageCrash() {
        guard let crashing = state.newTab(url: URL(string: "chrome://crash")!, select: false) else {
            return fail("no chrome://crash tab")
        }
        waitFor("chrome://crash to crash", { crashing.isCrashed }, timeout: 20) {
            guard let report = crashing.lastCrash, case .page(_, let status, let code) = report.kind else {
                return self.fail("the page crash made no report (status \(crashing.tab?.terminationStatus ?? -1))")
            }
            let log = CrashReporter.shared.logURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
            guard log.split(separator: "\n").count == 1, log.contains("page \(status.description) (code \(code))") else {
                return self.fail("crashes.log is wrong: \(log)")
            }
            guard report.issueURL.absoluteString.hasPrefix("https://github.com/galto4ir/usun-browser/issues/new?") else {
                return self.fail("bad issue link \(report.issueURL)")
            }
            NSLog("Usun smoke: page crash logged: %@", log)
            self.endedFrozenTab = true
            // The browser goes on: a new tab loads.
            self.state.newTab(url: self.secondPageURL)
        }
    }

    private func startSleep() {
        let first = state.selectedID
        let media = state.newTab(url: config.url.deletingLastPathComponent().appendingPathComponent("media.html"))
        waitFor("media.html to play", { ["MEDIA-PLAYING", "MEDIA-BLOCKED"].contains { media?.tab?.title.hasPrefix($0) == true } }, timeout: 20) {
            guard media?.tab?.title == "MEDIA-PLAYING" else {
                return self.fail("media.html could not play: \(media?.tab?.title ?? "no tab")")
            }
            let quiet = self.state.newTab(url: self.secondPageURL)
            // A pinned tab sleeps too; one the user keeps awake doesn't.
            let pinned = self.state.newTab(url: self.secondPageURL)
            let awake = self.state.newTab(url: self.secondPageURL)
            let loadedAll = { [quiet, pinned, awake].allSatisfy { $0?.tab.map { !$0.isLoading && !$0.title.isEmpty } ?? false } }
            self.waitFor("tab-two.html to load", loadedAll) {
                guard let first, let media, let quiet, let pinned, let awake else { return self.fail("tabs missing") }
                self.state.togglePin(pinned.id)
                TabSleepSettings.shared.setKeepAwake(awake.id, true)
                self.state.select(first)
                self.state.sleepIdleTabs(at: Date().addingTimeInterval(16 * 60)) {
                    TabSleepSettings.shared.setKeepAwake(awake.id, false)
                    guard self.state.list.tab(id: pinned.id)?.section == .pinned else { return self.fail("the tab wasn't pinned") }
                    guard !pinned.isLoaded else { return self.fail("the idle pinned tab is still loaded") }
                    guard awake.isLoaded else { return self.fail("the tab kept awake was put to sleep") }
                    self.checkSlept(first: first, media: media, quiet: quiet)
                }
            }
        }
    }

    private func checkSlept(first: String, media: TabViewModel, quiet: TabViewModel) {
        guard !quiet.isLoaded else { return fail("the idle tab-two.html is still loaded") }
        guard media.isLoaded else { return fail("media.html, playing sound, was put to sleep") }
        guard state.model(first)?.isLoaded == true else { return fail("the shown tab was put to sleep") }
        guard state.list.tab(id: quiet.id) != nil else { return fail("the sleeping tab left the sidebar") }
        // Shown again, it loads its page: the run passes on tab-two.html's title.
        checkedSleep = true
        state.select(quiet.id)
    }

    // MARK: pip

    /// Leaves pip.html for a new tab: its video goes to a resizable picture-in-picture
    /// window and the sidebar lists it; back on it, the video returns. Left again, the
    /// sidebar row's close button closes the window and pauses the video.
    private func startPiP(_ video: TabViewModel) {
        let windowsBefore = Set(NSApp.windows.map(ObjectIdentifier.init))
        let pipWindow = { NSApp.windows.first { !windowsBefore.contains(ObjectIdentifier($0)) && $0.isVisible } }
        let listed = { PictureInPictureTracker.shared.models.contains { $0 === video } }
        let other = state.newTab(url: secondPageURL)
        waitFor("the video to enter picture-in-picture, on every desktop, on leaving its tab", {
            video.tab?.title == "PIP-ON" && video.isInPictureInPicture && listed()
                && pipWindow()?.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]) == true
        }) {
            guard let window = pipWindow() else { return self.fail("no picture-in-picture window") }
            guard window.styleMask.contains(.resizable) else { return self.fail("the picture-in-picture window can't be resized") }
            guard PictureInPictureTracker.isPictureInPictureWindow(window) else {
                return self.fail("the picture-in-picture window isn't recognised as one")
            }
            guard let screen = window.screen,
                  window.frame.equalTo(PictureInPictureTracker.topRightFrame(size: window.frame.size, on: screen)) else {
                return self.fail("the picture-in-picture window isn't in the top-right corner: \(NSStringFromRect(window.frame))")
            }
            self.state.select(video.id)
            self.waitFor("the video to come back on returning to its tab", {
                video.tab?.title == "PIP-OFF" && !video.isInPictureInPicture && !listed()
            }) {
                guard let other else { return self.fail("no second tab") }
                self.state.select(other.id)
                self.waitFor("the video to enter picture-in-picture again", { video.tab?.title == "PIP-ON" && listed() }) {
                    // "Back to tab" in the window: the video leaves still playing.
                    video.tab?.exitPictureInPicture()
                    self.waitFor("back to tab to show the video's tab", {
                        self.state.selectedID == video.id && video.tab?.title == "PIP-OFF" && !listed()
                    }) {
                        self.state.select(other.id)
                        // Still on every desktop after Chromium showed the window again.
                        self.waitFor("the video to enter picture-in-picture a third time, on every desktop", {
                            video.tab?.title == "PIP-ON" && listed()
                                && pipWindow()?.collectionBehavior.contains(.canJoinAllSpaces) == true
                        }) {
                            video.tab?.closePictureInPicture()  // the sidebar row's close button
                            self.waitFor("the close button to close it and pause", {
                                video.tab?.title == "PIP-OFF-PAUSED" && !listed() && pipWindow() == nil
                            }) {
                                // Closing is not "back to tab": the selection stays.
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                                    guard self.state.selectedID == other.id else {
                                        return self.fail("closing picture-in-picture jumped to the video's tab")
                                    }
                                    self.checkRaceBack(video, other: other)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Leaves the video's tab and comes straight back, before picture-in-picture has
    /// opened: once it opens it must close again by itself (the video stays in the page).
    private func checkRaceBack(_ video: TabViewModel, other: TabViewModel) {
        state.select(video.id)
        video.tab?.reload()  // plays again (the close button paused it)
        waitFor("pip.html to play again", { video.tab?.title == "PIP-PLAYING" && self.state.selectedID == video.id }) {
            var entered = false
            self.pipSink = video.$isInPictureInPicture.sink { if $0 { entered = true } }
            self.state.select(other.id)
            self.state.select(video.id)
            self.waitFor("the video to enter and leave picture-in-picture by itself", {
                entered && video.tab?.title == "PIP-OFF" && !video.isInPictureInPicture
            }) {
                self.pipSink = nil
                self.finish(ok: true)
            }
        }
    }

    // MARK: bench-switch

    /// 20 tabs in profile 1, a second profile with 20 more, then the measurements.
    private func startSwitchBench() {
        for _ in 1..<Self.benchTabCount { state.newTab(url: secondPageURL) }
        waitFor("profile 1's tabs to load", { self.allLoaded(self.state) }, timeout: 60) {
            do {
                let second = try self.session.profiles.create(
                    name: "Bench Two", icon: "🪐", color: "#6aa8ff",
                    theme: ProfileTheme(appearance: .dark, intensity: 0.5, grain: 0.3))
                guard self.session.switchTo(second.id) else { return self.fail("could not switch") }
                for _ in 0..<Self.benchTabCount { self.state.newTab(url: self.secondPageURL) }
                self.waitFor("profile 2's tabs to load", { self.allLoaded(self.state) }, timeout: 60) {
                    self.measureTabSwitches(remaining: 12, samples: [])
                }
            } catch {
                self.fail("could not create a profile: \(error)")
            }
        }
    }

    private func allLoaded(_ state: WindowState) -> Bool {
        let tabs = state.list.all.compactMap { state.model($0.id) }
        return tabs.count >= Self.benchTabCount
            && tabs.allSatisfy { $0.tab.map { !$0.isLoading && !$0.title.isEmpty } ?? false }
    }

    /// One sample: `action`, then the window's frames for `duration` seconds.
    private func sample(_ duration: TimeInterval, _ action: () -> Void,
                        then: @escaping (FrameMonitor.Sample) -> Void) {
        guard let view = window?.contentView else { return fail("no window to measure") }
        let monitor = FrameMonitor(view: view)
        frameMonitor = monitor
        monitor.start()
        let start = CACurrentMediaTime()
        action()
        let call = CACurrentMediaTime() - start
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            then(monitor.stop(callTime: call))
        }
    }

    private func measureTabSwitches(remaining: Int, samples: [FrameMonitor.Sample]) {
        guard remaining > 0 else {
            report("tab switch", samples)
            return measureProfileSwitches(remaining: 10, samples: [])
        }
        let ids = state.list.all.map(\.id)
        // Round four tabs far apart in the list, as people go back and forth between a few.
        let next = ids[[2, 9, 15, 5][remaining % 4] % ids.count]
        sample(0.5, { state.select(next) }) { result in
            self.measureTabSwitches(remaining: remaining - 1, samples: samples + [result])
        }
    }

    private func measureProfileSwitches(remaining: Int, samples: [FrameMonitor.Sample]) {
        guard remaining > 0 else {
            report("profile switch", samples)
            return measureSidebarToggles(remaining: 10, samples: [])
        }
        guard let controller = window?.windowController as? BrowserWindowController,
              let other = session.profiles.profiles.map(\.id).first(where: { $0 != state.profileRecord.id })
        else { return fail("no other profile") }
        sample(0.9, { controller.slide.show(other) }) { result in
            self.measureProfileSwitches(remaining: remaining - 1, samples: samples + [result])
        }
    }

    /// Hiding and showing the sidebar (⌘S), in turn: the page beside it grows and shrinks.
    private func measureSidebarToggles(remaining: Int, samples: [FrameMonitor.Sample]) {
        guard remaining > 0 else {
            report("sidebar toggle", samples)
            state.sidebarVisible = true
            return finish(ok: true)
        }
        guard let controller = window?.windowController as? BrowserWindowController else {
            return fail("no window controller")
        }
        sample(0.5, { state.sidebarVisible.toggle() }) { result in
            // Once the slide has ended, both must be where they belong.
            let layout = controller.sidebarLayoutForTesting
            let inset = Theme.contentInset
            let width = SidebarWidthSetting.shared.width
            let visible = self.state.sidebarVisible
            let ok = abs(layout.sidebarX - (visible ? 0 : -width)) < 1
                && abs(layout.pageX - (visible ? width : inset)) < 1
                && abs(layout.pageRight - (layout.windowWidth - inset)) < 1
            guard ok else { return self.fail("sidebar slide ended out of place: \(layout), visible \(visible)") }
            self.measureSidebarToggles(remaining: remaining - 1, samples: samples + [result])
        }
    }

    // MARK: bench-swipe

    /// Profile 1 with 3 tabs; profile 2 with 3 tabs, shown once (held); profile 3 never
    /// shown (a still copy while swiping). Back on profile 1, swipe to 2, then to 3.
    /// bench-library: see SmokeConfig.Scenario.benchLibrary.
    private func startLibraryBench() {
        guard let controller = window?.windowController as? BrowserWindowController else { return fail("no window") }
        // USUN_BENCH_PROFILES=n: n more Profiles of 15 tabs, held by the window as after
        // switching to them (their sidebars stay built, hidden, beside the shown one).
        let extra = Int(ProcessInfo.processInfo.environment["USUN_BENCH_PROFILES"] ?? "") ?? 0
        if extra > 0 {
            let first = state.profileRecord.id
            do {
                for p in 0..<extra {
                    let profile = try session.profiles.create(
                        name: "Bench \(p)", icon: "🪐", color: "#6aa8ff",
                        theme: ProfileTheme(appearance: .dark, intensity: 0.25, grain: 0))
                    guard session.switchTo(profile.id) else { return fail("could not switch") }
                    for _ in 0..<15 { state.newTab(url: secondPageURL, select: false) }
                }
            } catch {
                return fail("could not create a profile: \(error)")
            }
            guard session.switchTo(first) else { return fail("could not switch back") }
        }
        var folders: [String] = []
        for f in 0..<3 {
            var ids: [String] = []
            for _ in 0..<10 {
                guard let tab = state.newTab(url: secondPageURL, select: false) else { return fail("no tab") }
                state.togglePin(tab.id)
                ids.append(tab.id)
            }
            guard let folder = state.newFolder(moving: ids[0], title: "Folder \(f)") else { return fail("no folder") }
            for id in ids.dropFirst() { state.moveTab(id, toFolder: folder) }
            folders.append(folder)
        }
        // USUN_BENCH_ONLY=folders or library: only that part, repeated more (for profiling).
        let only = ProcessInfo.processInfo.environment["USUN_BENCH_ONLY"]
        let toggles = only == "library" ? 0 : only == "folders" ? 40 : 10
        let opens = only == "folders" ? 0 : only == "library" ? 15 : 6
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            self.measureFolderToggles(folders[1], remaining: toggles, samples: []) {
                self.measureLibrary(controller, remaining: opens, opens: [], closes: []) {
                    if only != nil { return self.finish(ok: true) }
                    MainActor.assumeIsolated { controller.library.open(.downloads) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {  // thumbnails settle
                        self.measureLibraryScroll(remaining: 4, samples: []) {
                            MainActor.assumeIsolated { controller.library.close() }
                            self.finish(ok: true)
                        }
                    }
                }
            }
        }
    }

    private func measureFolderToggles(_ folder: String, remaining: Int, samples: [FrameMonitor.Sample],
                                      then: @escaping () -> Void) {
        guard remaining > 0 else { if !samples.isEmpty { report("folder toggle", samples) }; return then() }
        sample(0.5, { state.toggleFolder(folder) }) { result in
            self.measureFolderToggles(folder, remaining: remaining - 1, samples: samples + [result], then: then)
        }
    }

    private func measureLibrary(_ controller: BrowserWindowController, remaining: Int,
                                opens: [FrameMonitor.Sample], closes: [FrameMonitor.Sample],
                                then: @escaping () -> Void) {
        guard remaining > 0 else {
            if !opens.isEmpty {
                report("library open", opens)
                report("library close", closes)
            }
            return then()
        }
        sample(0.7, { MainActor.assumeIsolated { controller.library.open(.downloads) } }) { opened in
            self.sample(0.7, { MainActor.assumeIsolated { controller.library.close() } }) { closed in
                self.measureLibrary(controller, remaining: remaining - 1, opens: opens + [opened],
                                    closes: closes + [closed], then: then)
            }
        }
    }

    /// Scrolls the Library's list down 1600 pt and back up, 40 pt a frame, as a trackpad does.
    private func measureLibraryScroll(remaining: Int, samples: [FrameMonitor.Sample], then: @escaping () -> Void) {
        guard remaining > 0 else { report("library scroll", samples); return then() }
        func scrollViews(_ view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? [] + view.subviews.flatMap(scrollViews)
        }
        guard let content = window?.contentView,
              let list = scrollViews(content)
                .filter({ !$0.isHiddenOrHasHiddenAncestor && ($0.documentView?.frame.height ?? 0) > 1500 })
                .max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) })
        else { return fail("no Library list to scroll") }
        sample(1.9, {
            var y: CGFloat = 0
            var step = 0
            func tick() {
                step += 1
                y = step <= 40 ? y + 40 : max(0, y - 40)
                list.contentView.scroll(to: NSPoint(x: 0, y: y))
                list.reflectScrolledClipView(list.contentView)
                if step < 80 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.016, execute: tick) }
            }
            tick()
        }) { result in
            self.measureLibraryScroll(remaining: remaining - 1, samples: samples + [result], then: then)
        }
    }

    /// bench-resize: see SmokeConfig.Scenario.benchResize.
    private func startResizeBench() {
        guard let window else { return fail("no window") }
        // USUN_BENCH_PROFILES=n: n more Profiles of 15 tabs, held by the window (their
        // sidebars stay built, hidden, beside the shown one).
        let extra = Int(ProcessInfo.processInfo.environment["USUN_BENCH_PROFILES"] ?? "") ?? 0
        if extra > 0 {
            let first = state.profileRecord.id
            do {
                for p in 0..<extra {
                    let profile = try session.profiles.create(
                        name: "Bench \(p)", icon: "🪐", color: "#6aa8ff",
                        theme: ProfileTheme(appearance: .dark, intensity: 0.25, grain: 0))
                    guard session.switchTo(profile.id) else { return fail("could not switch") }
                    for _ in 0..<15 { state.newTab(url: secondPageURL, select: false) }
                }
            } catch {
                return fail("could not create a profile: \(error)")
            }
            guard session.switchTo(first) else { return fail("could not switch back") }
        }
        for _ in 0..<30 {
            guard let tab = state.newTab(url: secondPageURL, select: false) else { return fail("no tab") }
            state.togglePin(tab.id)
        }
        // USUN_BENCH_START=1: resize with the start page shown (a new blank tab), not a page.
        if ProcessInfo.processInfo.environment["USUN_BENCH_START"] != nil, state.newTab() == nil {
            return fail("no new tab")
        }
        let start = window.frame
        if start.width < 1200 {
            window.setFrame(NSRect(x: start.minX, y: start.minY, width: 1200, height: max(start.height, 800)), display: true)
        }
        let rounds = Int(ProcessInfo.processInfo.environment["USUN_BENCH_ROUNDS"] ?? "") ?? 3
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            self.resizeRounds("window", rounds, step: { offset in
                var frame = window.frame
                frame.size.width = 1200 - offset
                window.setFrame(frame, display: true)
            }) {
                let width = SidebarWidthSetting.shared.width
                self.resizeRounds("sidebar edge", rounds, step: { offset in
                    SidebarWidthSetting.shared.preview(width + offset / 3)
                }) {
                    SidebarWidthSetting.shared.preview(width)
                    SidebarWidthSetting.shared.save()
                    self.finish(ok: true)
                }
            }
        }
    }

    /// `rounds` drags: 50 steps of 8 pt in, 50 back out, one every 16 ms. Each step's call
    /// is timed, and the frames meanwhile.
    private func resizeRounds(_ name: String, _ rounds: Int, step: @escaping (CGFloat) -> Void,
                              then: @escaping () -> Void) {
        guard let view = window?.contentView else { return fail("no window") }
        var calls: [Double] = []
        var samples: [FrameMonitor.Sample] = []
        func round(_ left: Int) {
            guard left > 0 else {
                calls.sort()
                NSLog("Usun bench: %@ resize step ×%d: median %.1f ms, p90 %.1f ms, max %.1f ms",
                      name, calls.count, calls[calls.count / 2] * 1000, calls[calls.count * 9 / 10] * 1000,
                      (calls.last ?? 0) * 1000)
                report("\(name) resize", samples)
                return then()
            }
            let monitor = FrameMonitor(view: view)
            frameMonitor = monitor
            monitor.start()
            var index = 0
            func tick() {
                index += 1
                let offset = CGFloat(index <= 50 ? index : 100 - index) * 8
                let begin = CACurrentMediaTime()
                step(offset)
                calls.append(CACurrentMediaTime() - begin)
                if index < 100 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.016, execute: tick)
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        samples.append(monitor.stop(callTime: 0))
                        round(left - 1)
                    }
                }
            }
            tick()
        }
        round(rounds)
    }

    private func startSwipeBench() {
        for _ in 0..<2 { state.newTab(url: secondPageURL) }
        do {
            let first = state.profileRecord.id
            let second = try session.profiles.create(
                name: "Swipe Two", icon: "🪐", color: "#6aa8ff",
                theme: ProfileTheme(appearance: .dark, intensity: 0.5, grain: 0.3))
            guard session.switchTo(second.id) else { return fail("could not switch") }
            for _ in 0..<3 { state.newTab(url: secondPageURL) }
            let third = try session.profiles.create(
                name: "Swipe Three", icon: "🌙", color: "#e0a040",
                theme: ProfileTheme(appearance: .dark, intensity: 0.5, grain: 0.3))
            // Saved tabs, as a profile restored at launch has: the window prepares it in the
            // background and shows it for the first time at the swipe.
            let now = Date()
            try session.profiles.store.replaceOpenTabs(profileID: third.id, with: (0..<3).map {
                TabRecord(profileID: third.id, position: $0, url: secondPageURL.absoluteString,
                          title: "Usun Tab Two", lastActive: now, created: now)
            })
            guard session.switchTo(first) else { return fail("could not switch back") }
        } catch {
            return fail("could not create a profile: \(error)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            self.swipe(name: "held", then: {
                self.swipe(name: "peek", then: { self.finish(ok: true) })
            })
        }
    }

    /// One swipe toward the next profile, as the trackpad reports it: 8 pt every 16 ms to
    /// 60% of the sidebar's width, then the fingers lift. Pictures at 30% and 60%, then
    /// 0, 50, 150 and 700 ms after the lift.
    private func swipe(name: String, then: @escaping () -> Void) {
        guard let controller = window?.windowController as? BrowserWindowController,
              let view = window?.contentView else { return fail("no window") }
        let slide = controller.slide
        let width = SidebarWidthSetting.shared.width - 2 * Theme.contentInset
        let monitor = FrameMonitor(view: view)
        frameMonitor = monitor
        monitor.start()
        let from = state.profileRecord.id
        slide.swipeBegan()
        var distance: CGFloat = 0
        var shot30 = false
        var liftTime: CFTimeInterval = 0
        func step() {
            distance -= 8
            slide.swipeChanged(distance)
            if !shot30, -distance >= 0.3 * width { shot30 = true; snapshot("\(name)-1-30pct") }
            if -distance < 0.6 * width {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { step() }
                return
            }
            snapshot("\(name)-2-60pct")
            let lift = CACurrentMediaTime()
            slide.swipeEnded(velocity: -500)
            liftTime = CACurrentMediaTime() - lift
            // At the lift nothing heavy runs (it froze the slide halfway): the neighbour
            // slides fully in, and the profile switches once it is there.
            guard self.state.profileRecord.id == from, slide.isOnScreen(.trailing) else {
                return self.fail("swipe \(name): switched at the lift instead of after the slide")
            }
            snapshot("\(name)-3-lift")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.snapshot("\(name)-4-50ms") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.snapshot("\(name)-5-150ms") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                self.snapshot("\(name)-6-700ms")
                guard slide.settling == nil, !slide.isOnScreen(.leading) else {
                    return self.fail("swipe \(name): the old profile's sidebar still drawn after the settle")
                }
                self.report("swipe to \(name) profile", [monitor.stop(callTime: liftTime)])
                guard self.state.profileRecord.id != from else { return self.fail("swipe \(name) did not switch") }
                then()
            }
        }
        step()
    }

    private func snapshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["USUN_SNAPSHOT_DIR"], !dir.isEmpty else { return }
        WindowSnapshot.save(to: (dir as NSString).appendingPathComponent(name + ".png"))
    }

    private func report(_ name: String, _ samples: [FrameMonitor.Sample]) {
        func ms(_ seconds: Double) -> String { String(format: "%.0f", seconds * 1000) }
        let calls = samples.map(\.callTime).sorted()
        let worst = samples.map(\.longestFrame).sorted()
        let dropped = samples.map(\.slowFrames).reduce(0, +)
        NSLog("Usun bench: %@ ×%d: call median %@ ms max %@ ms; longest frame median %@ ms max %@ ms; frames over 25 ms: %d",
              name, samples.count, ms(calls[calls.count / 2]), ms(calls.last ?? 0),
              ms(worst[worst.count / 2]), ms(worst.last ?? 0), dropped)
    }

    static let importCookieURL = "https://import.usun.test/"
    static let importCookieName = "usun_import"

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
                // Nothing to import: Make it yours, a violet planet Profile, Continue.
                guard let flow, flow.step == .yours, flow.yours != nil else { return }
                flow.yours?.color = "#8b5cf6"
                flow.yours?.icon = "🪐"
                flow.keepYours()
                break
            }
            guard let flow, flow.step == .choose, flow.canStart else { return }
            flow.start()
        case 2 where config.scenario == .welcomeFresh:
            guard flow == nil else { return fail("Continue did not close the card") }
            guard !WelcomeState.isPending(in: store) else { return fail("the welcome is still pending") }
            let profile = session.profiles.profile(state.profileRecord.id)
            guard profile?.color == "#8b5cf6", profile?.icon == "🪐" else {
                return fail("Make it yours was not saved: \(String(describing: profile))")
            }
            return finish(ok: true)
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

    /// import: once the first page has loaded, everything in the fixture folder is
    /// imported (ImportController, as the import card does) and checked; then the window
    /// switches to the new profile and its favorite must load.
    private func checkImportStep(_ selected: TabViewModel, title: String, onFirstProfile: Bool) {
        switch dockStep {
        case 0:
            guard onFirstProfile, title == Self.firstPageTitle else { return }
            let controller = ImportController(profiles: session.profiles)
            let choices = controller.choices()
            guard choices.count == 1, controller.runningBrowsers(for: choices).isEmpty else {
                return fail("expected 1 thing to import, found \(choices.map(\.id))")
            }
            importController = controller
            controller.run(
                choices, options: ImportOptions(),
                progress: { NSLog("Usun smoke: import: %@ %@", $0.choiceID, $0.stage.status) },
                completion: { [weak self] summary in self?.checkImport(summary) }
            )
        case 1:
            // The import and its checks are done: show the new profile's favorite.
            guard let id = importedProfileID else { return }
            guard session.switchTo(id) else { return fail("could not switch to the imported profile") }
            guard let favorite = state.list.favorites.first else { return fail("the imported profile shows no favorite") }
            // The window's own tab list has the folders too (it saves them on quit).
            let tree = Self.describe(state.list.pinnedTree)
            guard tree == Self.importedTree else { return fail("the window shows Pinned as \(tree)") }
            state.select(favorite.id)
            // Closed in this run, it must come back closed (import-check).
            guard let inner = state.list.folders.first(where: { $0.title == "Smoke Inner" }), inner.isOpen else {
                return fail("the imported folder “Smoke Inner” is missing or closed")
            }
            state.toggleFolder(inner.id)
        case 2:
            guard !onFirstProfile, selected.id == state.list.favorites.first?.id, title == config.expectedTitle else { return }
            finish(ok: true)
            return
        default:
            return
        }
        NSLog("Usun smoke: import step \(dockStep) done")
        dockStep += 1
    }

    /// Everything the fixture holds must have arrived in one new profile, and its cookie
    /// (decrypted) in that profile only. Every problem is reported, not just the first.
    private func checkImport(_ summary: ImportSummary) {
        importController = nil
        let profiles = session.profiles
        let store = profiles.store
        var problems: [String] = []
        guard summary.profiles.count == 1, let imported = summary.profiles.first, !imported.profileID.isEmpty,
              let record = profiles.profile(imported.profileID)
        else { return fail("the import did not create one profile: \(summary.profiles.map(\.problems))") }
        let id = record.id

        if record.name != "Smoke Space" || record.icon != "🧪" || record.color != "#666789" {
            problems.append("the new profile is \(record.name) \(record.icon) \(record.color)")
        }
        if record.appearance != .dark || abs(record.intensity - 0.6) > 0.0001 || abs(record.grain - 0.4) > 0.0001 {
            problems.append("its theme is \(record.appearance) \(record.intensity) \(record.grain), not dark 0.6 0.4")
        }
        // The Arc profile's favorite in Favorites; Pinned with its folders; Today.
        let list = TabList((try? store.openTabs(profileID: id)) ?? [], folders: (try? store.folders(profileID: id)) ?? [],
                       splits: (try? store.splits(profileID: id)) ?? [])
        let tree = Self.describe(list.pinnedTree)
        let expectedTree = Self.importedTree
        if list.favorites.count != 1 || !(list.favorites.first?.url.hasSuffix("/smoke.html?favorite") ?? false)
            || tree != expectedTree
            || list.today.count != 1 || !(list.today.first?.url.hasSuffix("/" + Self.secondPageName) ?? false) {
            problems.append(
                "its favorites are \(list.favorites.map(\.url)), Pinned is \(tree) (not \(expectedTree)), "
                    + "Today is \(list.today.map(\.url))"
            )
        }
        // Arc's cached icon of the icon.usun.test tab, by its host, in the new profile only.
        let iconFile = URL(fileURLWithPath: ProcessInfo.processInfo.environment["USUN_SMOKE_IMPORT_ROOT"] ?? "")
            .appendingPathComponent("Arc/SidebarItemsFaviconCache")
            .appendingPathComponent(ArcSidebar.iconCacheName(forItemID: "tab-icon"))
        let icon = profiles.favicons?.pngData(forURL: "https://icon.usun.test/some/page", profileID: id)
        if icon == nil || icon != (try? Data(contentsOf: iconFile)) {
            problems.append("the cached icon of icon.usun.test is \(icon.map { "\($0.count) other bytes" } ?? "missing")")
        }
        if profiles.favicons?.pngData(forURL: "https://icon.usun.test/", profileID: ProfileRecord.firstProfile.id) != nil {
            problems.append("the cached icon leaked into the first profile")
        }
        let bookmarks = ((try? store.bookmarks.all(profileID: id)) ?? []).map(\.url)
        if bookmarks != ["https://import.usun.test/bookmark"] {
            problems.append("its bookmarks are \(bookmarks)")
        }
        let found = ((try? store.history.search(profileID: id, query: "Import History", limit: 5)) ?? []).map(\.url)
        if found != ["https://import.usun.test/history"] {
            problems.append("searching its history for “Import History” found \(found)")
        }
        if imported.tabs != 5 || imported.bookmarks != 1 || imported.history != 1
            || imported.cookiesFound != 1 || imported.cookiesImported != 1 {
            problems.append(
                "the summary counts \(imported.tabs) tabs, \(imported.bookmarks) bookmarks, \(imported.history) history "
                    + "entries, \(imported.cookiesImported) of \(imported.cookiesFound) cookies"
            )
        }
        if imported.savedPasswords != 2 {
            problems.append("the summary counts \(imported.savedPasswords) saved passwords, not 2")
        }
        // Both passwords, decrypted, in the new profile only (made up, so they may be shown).
        let logins = (try? store.passwords.logins(profileID: id)) ?? []
        let secrets = logins.map { "\($0.origin) \($0.username) \((try? store.passwords.password(of: $0.id)) ?? "?")" }
        if imported.passwordsImported != 2
            || secrets != ["https://a.example ann smoke-a", "https://b.example bob smoke-b"] {
            problems.append("its passwords are \(secrets), \(imported.passwordsImported) counted")
        }
        if (try? store.passwords.logins(profileID: ProfileRecord.firstProfile.id))?.isEmpty != true {
            problems.append("the passwords leaked into the first profile")
        }
        if !imported.problems.isEmpty {
            problems.append("the summary lists problems: \(imported.problems)")
        }

        guard let first = profiles.context(for: ProfileRecord.firstProfile.id), let new = profiles.context(for: id) else {
            return fail((problems + ["no context for the first or the imported profile"]).joined(separator: "; "))
        }
        new.cookies(forURL: Self.importCookieURL) { [weak self] newCookies in
            first.cookies(forURL: Self.importCookieURL) { firstCookies in
                guard let self else { return }
                // The value is never logged, as for real cookies.
                if let cookie = newCookies.first(where: { $0.name == Self.importCookieName }) {
                    if cookie.value != "imported" {
                        problems.append("the imported cookie has another value")
                    }
                    if cookie.domain != ".import.usun.test" || !cookie.secure || cookie.httpOnly
                        || cookie.sameSite != .lax || cookie.expires == nil {
                        problems.append("the imported cookie lost its domain, Secure, SameSite or expiry")
                    }
                } else {
                    problems.append("the cookie is not in the imported profile")
                }
                if firstCookies.contains(where: { $0.name == Self.importCookieName }) {
                    problems.append("the cookie leaked into the first profile")
                }
                if problems.isEmpty {
                    self.importedProfileID = id
                } else {
                    self.fail(problems.joined(separator: "; "))
                }
            }
        }
    }

    /// The imported profile's Pinned section, as `describe` writes it.
    static let importedTree = "smoke.html, Smoke Folder[https://icon.usun.test/], Smoke Inner[https://inner.usun.test/]"

    /// A Pinned tree in one line: file pages by name, folders with their children in [].
    static func describe(_ nodes: [PinnedNode]) -> String {
        nodes.map { node -> String in
            switch node {
            case .tab(let tab): return tab.url.hasPrefix("file:") ? (tab.url as NSString).lastPathComponent : tab.url
            case .folder(let folder, let children): return "\(folder.title)[\(describe(children))]"
            }
        }.joined(separator: ", ")
    }

    /// import-check: the window is back on the imported profile with its favorite selected,
    /// its folders as the import run saved them (the inner one closed), and the tab that
    /// hasn't loaded shows its saved site icon.
    private func restoredImportProblem() -> String? {
        guard state.profileRecord.id != ProfileRecord.firstProfile.id else {
            return "the main window shows profile 1, not the imported profile"
        }
        let list = state.list
        guard list.favorites.count == 1, let favorite = list.favorites.first,
              favorite.url.hasSuffix("/smoke.html?favorite") else {
            return "the restored favorites are \(list.favorites.map(\.url))"
        }
        guard state.selectedID == favorite.id else { return "the favorite is not selected" }
        let tree = Self.describe(list.pinnedTree)
        guard tree == Self.importedTree else { return "the restored Pinned is \(tree), not \(Self.importedTree)" }
        let open = Dictionary(uniqueKeysWithValues: list.folders.map { ($0.title, $0.isOpen) })
        guard open["Smoke Folder"] == true, open["Smoke Inner"] == false else {
            return "the restored folders' open states are \(open)"
        }
        guard let iconTab = list.pinned.first(where: { $0.url == "https://icon.usun.test/" }),
              let model = state.model(iconTab.id) else { return "the icon.usun.test tab is missing" }
        guard !model.isLoaded, model.favicon != nil else {
            return "the unloaded icon.usun.test tab \(model.isLoaded ? "loaded" : "shows no saved site icon")"
        }
        return nil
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
                // Light: the window's appearance must follow it (dark for the first profile).
                let second = try profiles.create(
                    name: "Smoke Two", icon: "🪐", color: "#6aa8ff",
                    theme: ProfileTheme(appearance: .light, intensity: 0.5, grain: 0.3)
                )
                if let problem = self.appearanceProblem(expected: .darkAqua) { return self.fail(problem) }
                guard self.session.switchTo(second.id) else {
                    return self.fail("could not switch to the new profile")
                }
                if let problem = self.appearanceProblem(expected: .aqua) { return self.fail(problem) }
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

    /// The Pinned tree session-write leaves (smoke.html inside the closed folder).
    static let sessionTree = "Smoke Inner[], Smoke Folder[smoke.html]"

    /// session-write, once tab-two.html (a Today tab) has loaded: a favorite, an
    /// empty folder, and a closed folder with the first tab inside, all made through the
    /// sidebar's own WindowState operations. Then a tab is archived before anything is
    /// saved, so the archive has to save the new folders too.
    private func buildSessionTree() -> String? {
        guard let first = state.list.all.first(where: { $0.url.hasSuffix("/smoke.html") }) else {
            return "the first tab is missing"
        }
        guard let favoriteURL = URL(string: config.url.absoluteString + "?favorite"),
              let favorite = state.newTab(url: favoriteURL, select: false),
              let extra = state.newTab(select: false) else { return "could not open the extra tabs" }
        state.addToFavorites(favorite.id)
        guard let folder = state.newFolder(), let inner = state.newFolder() else {
            return "could not create the folders"
        }
        state.renameFolder(folder, to: "Smoke Folder")
        state.renameFolder(inner, to: "  Smoke Inner ")
        state.moveTab(first.id, toFolder: folder)
        state.toggleFolder(folder)
        if let problem = selectedTabInClosedFolderProblem(first.id, folder: folder) { return problem }
        state.archiveTab(extra.id)
        if state.list.contains(id: extra.id) { return "archiving after creating folders failed" }
        if state.renamingFolderID != nil { return "a folder is still being renamed" }
        let tree = Self.describe(state.list.pinnedTree)
        return tree == Self.sessionTree ? nil : "the Pinned tree is \(tree), not \(Self.sessionTree)"
    }

    /// session-write: a folder deletion asked for while a sheet is on the window is never
    /// dropped: nothing is asked or deleted during the sheet, and once it ends the
    /// confirmation appears; agreeing deletes the folder and its tab. Then the run finishes.
    private func checkFolderDeletionDuringASheet() {
        guard let window, let doomed = state.newFolder(), let tab = state.newTab(select: false) else {
            return fail("could not make the folder to delete")
        }
        state.renameFolder(doomed, to: "Doomed")
        state.moveTab(tab.id, toFolder: doomed)
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 80), styleMask: [.titled],
                             backing: .buffered, defer: false)
        window.beginSheet(sheet)
        state.requestDeleteFolder(doomed)
        guard window.attachedSheet === sheet, state.list.folder(id: doomed) != nil else {
            return fail("a folder deletion during a sheet asked or deleted at once")
        }
        window.endSheet(sheet)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak window] in
            guard let self, let window else { return }
            guard let alert = window.attachedSheet, alert !== sheet else {
                return self.fail("the folder deletion asked for during a sheet was dropped")
            }
            window.endSheet(alert, returnCode: .alertFirstButtonReturn)
            DispatchQueue.main.async {
                guard self.state.list.folder(id: doomed) == nil, !self.state.list.contains(id: tab.id) else {
                    return self.fail("agreeing to the queued confirmation did not delete the folder")
                }
                let tree = Self.describe(self.state.list.pinnedTree)
                guard tree == Self.sessionTree else { return self.fail("after the deletion the Pinned tree is \(tree)") }
                self.checkUnloadingAFavorite()
            }
        }
    }

    /// session-write: ⌘W on the selected favorite unloads it, as in Arc: it stays in
    /// Favorites (the same model, without a browser), the selection moves on, and
    /// selecting it loads it again. Then the Today tab is selected and the run finishes.
    private func checkUnloadingAFavorite() {
        guard let controller = window?.windowController as? BrowserWindowController,
              let favorite = state.list.favorites.first?.id, let model = state.model(favorite),
              let today = state.list.today.first?.id else { return fail("no favorite to unload") }
        state.select(favorite)
        guard state.selectedID == favorite, model.isLoaded else { return fail("could not select the favorite") }
        controller.usunCloseTab(nil)
        waitFor("⌘W on the favorite", { !model.isLoaded && self.state.selectedID != nil }) { [weak self] in
            guard let self else { return }
            guard self.state.list.favorites.map(\.id) == [favorite], self.state.model(favorite) === model else {
                return self.fail("⌘W removed the favorite: favorites are \(self.state.list.favorites.map(\.url))")
            }
            guard self.state.selectedID != favorite else { return self.fail("the unloaded favorite is still selected") }
            self.state.select(favorite)
            guard model.isLoaded else { return self.fail("selecting the unloaded favorite did not load it") }
            self.state.select(today)
            self.finish(ok: true)
        }
    }

    /// Calls `then` once `condition` holds (checked every 0.1 s), or fails after `timeout`.
    private func waitFor(_ what: String, _ condition: @escaping () -> Bool, timeout: TimeInterval = 10,
                         then: @escaping () -> Void) {
        let deadline = Date().addingTimeInterval(timeout)
        func poll() {
            if condition() { return then() }
            guard Date() < deadline else { return self.fail("timed out waiting for \(what)") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { poll() }
        }
        poll()
    }

    /// session-write: the selected tab never disappears into a closed folder. With
    /// `tabID` (inside the closed `folder`) selected, the sidebar's rows hold the folder
    /// and that one tab under it, nothing else of the folder; opened, the folder shows its
    /// rows as usual (the tab once). The folder is closed again and the Today tab selected.
    private func selectedTabInClosedFolderProblem(_ tabID: String, folder: String) -> String? {
        guard let today = state.selectedID else { return "no tab is selected" }
        let ids = { PinnedRow.rows(self.state.list.pinnedTree, selectedID: self.state.selectedID).map(\.id) }
        let closedWithout = ids()
        guard !closedWithout.contains("tab:" + tabID) else { return "a closed folder shows a tab that isn't selected" }
        state.select(tabID)
        let closed = ids()
        guard closed == closedWithout.flatMap({ $0 == "folder:" + folder ? [$0, "tab:" + tabID] : [$0] }) else {
            return "with the tab in the closed folder selected, the rows are \(closed)"
        }
        state.toggleFolder(folder)
        let open = ids()
        guard open == PinnedRow.rows(state.list.pinnedTree).map(\.id), open.filter({ $0 == "tab:" + tabID }).count == 1
        else { return "the opened folder's rows are \(open)" }
        state.toggleFolder(folder)
        state.select(today)
        return state.selectedID == today ? nil : "could not select the Today tab again"
    }

    /// session-check: the previous run's tabs are back: the favorite, smoke.html inside
    /// the closed "Smoke Folder" (with the open, empty "Smoke Inner" above it), tab-two.html
    /// in Today and selected; tabs that aren't shown haven't loaded; ⌘1–9 go favorites,
    /// Pinned (closed folders too), Today; the archived tab is in the archive.
    private func restoredSessionProblem() -> String? {
        let list = state.list
        let urls = list.all.map(\.url)
        guard list.favorites.count == 1, list.favorites[0].url.hasSuffix("/smoke.html?favorite") else {
            return "the restored favorites are \(list.favorites.map(\.url)) (all: \(urls))"
        }
        let tree = Self.describe(list.pinnedTree)
        guard tree == Self.sessionTree else { return "the restored Pinned is \(tree), not \(Self.sessionTree)" }
        let open = Dictionary(uniqueKeysWithValues: list.folders.map { ($0.title, $0.isOpen) })
        guard open == ["Smoke Folder": false, "Smoke Inner": true] else {
            return "the restored folders' open states are \(open)"
        }
        guard list.today.count == 1, list.today[0].url.hasSuffix("/" + Self.secondPageName) else {
            return "the restored Today tabs are \(list.today.map(\.url))"
        }
        let tabs = list.all
        guard tabs.count == 3 else { return "restored tabs are \(urls)" }
        guard state.selectedID == list.today[0].id else {
            return "the second tab is not selected"
        }
        for tab in tabs.dropLast() where state.model(tab.id)?.isLoaded != false {
            return "\(tab.url) loaded although it was not selected"
        }
        let shortcuts = [1, 2, 3, 4, 9].map { list.tab(forShortcut: $0)?.id ?? "none" }
        let expected = [tabs[0].id, tabs[1].id, tabs[2].id, "none", tabs[2].id]
        guard shortcuts == expected else { return "⌘1, 2, 3, 4, 9 pick \(shortcuts), not \(expected)" }
        let archived = (try? session.profiles.store.archivedTabs(profileID: state.profileRecord.id)) ?? []
        guard archived.count == 1 else { return "the archive holds \(archived.count) tabs, not 1" }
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
        if profiles.profiles[1].appearance != .light {
            return "profile 2's theme is \(profiles.profiles[1].appearance), not light"
        }
        if let problem = appearanceProblem(expected: .aqua) { return problem }
        let firstTabs = ((try? profiles.store.openTabs(profileID: ProfileRecord.firstProfile.id)) ?? []).map(\.url)
        guard firstTabs.count == 1, firstTabs[0].hasSuffix("/smoke.html") else {
            return "profile 1's saved tabs are \(firstTabs)"
        }
        return nil
    }

    /// profiles-check, on the light profile 2: the theme editor's model (what its popover
    /// changes) makes it dark with another colour, intensity and grain. The window follows
    /// at once while the store still has the old theme; renaming the profile meanwhile
    /// saves the name only; closing the editor (`commit`) saves the theme, keeping the new
    /// name. Then the Profile menu's icon action saves too.
    private func checkProfileMenu() {
        let profiles = session.profiles
        let id = state.profileRecord.id
        let editor = ThemeEditorModel(profiles: profiles, profileID: id)
        editor.color = "#8b5cf6"
        editor.appearance = .dark
        editor.intensity = 0.3
        editor.grain = 0.1
        guard let edited = editor.edited, edited.palette.hasLightText else {
            return fail("the edited theme has no light text, so the check would prove nothing")
        }
        let saved = { (try? profiles.store.profiles())?.first { $0.id == id } }
        guard saved()?.appearance == .light else { return fail("the theme was saved before the editor closed") }
        guard session.currentProfile.appearance == .dark else { return fail("the edited theme isn't shown") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            if let problem = self.appearanceProblem(expected: .darkAqua) { return self.fail("while editing: " + problem) }
            // Renaming while the editor is open saves the name, not the theme being previewed.
            let menu = ProfileMenuModel(session: self.session)
            menu.startRename(id)
            menu.finishRename(id, name: "  Smoke Renamed ")
            guard let during = saved(), during.name == "Smoke Renamed", during.appearance == .light,
                  menu.renamingProfileID == nil else {
                return self.fail("renaming while the theme editor is open saved \(String(describing: saved()))")
            }
            guard self.session.currentProfile.appearance == .dark, self.session.currentProfile.name == "Smoke Renamed" else {
                return self.fail("after the rename the window shows \(self.session.currentProfile)")
            }
            do {
                try editor.commit()
            } catch {
                return self.fail("the theme could not be saved: \(error)")
            }
            guard let record = saved(), record.theme == ProfileTheme(appearance: .dark, intensity: 0.3, grain: 0.1),
                  record.color == "#8b5cf6", record.name == "Smoke Renamed" else {
                return self.fail("the saved theme is \(String(describing: saved()))")
            }
            menu.setIcon(id, .symbol("star.fill"))
            guard let changed = saved(), changed.icon == "symbol:star.fill", changed.name == "Smoke Renamed",
                  changed.theme == record.theme else {
                return self.fail("after the icon action the profile is \(String(describing: saved()))")
            }
            self.checkPreparedNeighbour(deadline: Date().addingTimeInterval(8))
        }
    }

    /// page: the memory meter counts real processes. The tab knows its page's renderer
    /// process, that process is one of the app's (so the meter includes it), and the total is
    /// at least the app's own footprint plus the page's.
    private func checkMemory(_ model: TabViewModel, deadline: Date) {
        guard let pid = model.tab?.rendererPID, pid > 0, let page = model.processMemory else {
            guard Date() < deadline else { return fail("the tab never learned its renderer process") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.checkMemory(model, deadline: deadline)
            }
            return
        }
        let tree = MemoryUsage.processTree(root: getpid()) { parent in
            let count = proc_listchildpids(parent, nil, 0)
            guard count > 0 else { return [] }
            var pids = [Int32](repeating: 0, count: Int(count) + 8)
            let found = pids.withUnsafeMutableBytes { proc_listchildpids(parent, $0.baseAddress, Int32($0.count)) }
            return Array(pids.prefix(Int(max(0, found))))
        }
        guard tree.contains(pid) else { return fail("the renderer \(pid) is not under the app (\(tree))") }
        let usage = MemoryMeter.read()
        let own = MemoryMeter.footprint(of: getpid()) ?? 0
        guard usage.total == ProcessInfo.processInfo.physicalMemory, page > 0, own > 0,
              usage.used >= own + page else {
            return fail("memory: total \(usage.used) B, app \(own) B, page \(page) B")
        }
        NSLog("Usun smoke: memory %@ (%d processes, page %@)", usage.summary, tree.count, MemoryUsage.format(page))
        finish(ok: true)
    }

    /// profiles-check: profile 1, beside the shown one, is prepared in the background (its
    /// selected tab, smoke.html, loaded but not shown); switching to it shows that page at
    /// once, already loaded. Then back to profile 2.
    private func checkPreparedNeighbour(deadline: Date) {
        let first = ProfileRecord.firstProfile.id
        let second = session.current.profileRecord.id
        let ready = session.isPrepared(first)
            && session.states[first]?.selectionToShow.flatMap { session.states[first]?.model($0) }?.isLoaded == true
        guard ready else {
            guard Date() < deadline else { return fail("profile 1 was not prepared in the background") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.checkPreparedNeighbour(deadline: deadline)
            }
            return
        }
        guard session.switchTo(first) else { return fail("could not switch to the prepared profile 1") }
        guard session.current.profileRecord.id == first, !session.isPrepared(first),
              let selected = session.current.selected, selected.isLoaded,
              selected.url.hasSuffix("/smoke.html") else {
            return fail("the prepared profile 1 shows \(session.current.selected?.url ?? "no tab") (loaded: \(session.current.selected?.isLoaded ?? false))")
        }
        // Back to profile 2, which the run ends on (its tab is the one the script checks).
        guard session.switchTo(second), session.current.selected?.url.hasSuffix("/" + Self.secondPageName) == true else {
            return fail("switching back to profile 2 did not show its tab")
        }
        finish(ok: true)
    }

    /// Whether the window's appearance is `expected` (it follows the shown profile's theme).
    private func appearanceProblem(expected: NSAppearance.Name) -> String? {
        let name = window?.appearance?.name
        guard name == expected else {
            return "the window's appearance is \(name?.rawValue ?? "unset") on “\(session.currentProfile.name)”, "
                + "not \(expected.rawValue)"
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

    /// bench-memory: every site loaded (or 25 s), settled, measured; memory pressure; measured.
    private func startMemoryBench() {
        let urls = (ProcessInfo.processInfo.environment["USUN_BENCH_URLS"] ?? "")
            .split(separator: ",").compactMap { URL(string: String($0)) }
        for url in urls { state.newTab(url: url) }
        let first = state.list.all.first?.id
        if let first { state.select(first) }  // the others are background tabs now
        let tabCount = urls.count + 1
        let giveUp = Date().addingTimeInterval(25)  // a site that never stops loading
        waitFor("the sites to load", {
            Date() > giveUp
                || self.state.list.all.allSatisfy { self.state.model($0.id)?.tab.map { !$0.isLoading } ?? false }
        }, timeout: 30) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                self.logMemory("loaded", tabs: tabCount)
                (NSApp.delegate as? AppDelegate)?.relieveMemory(critical: true) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                        self.logMemory("relieved", tabs: tabCount)
                        self.finish(ok: true)
                    }
                }
            }
        }
    }

    private func logMemory(_ step: String, tabs: Int) {
        let usage = MemoryMeter.read()
        let loaded = state.list.all.filter { state.model($0.id)?.isLoaded == true }.count
        NSLog("Usun bench memory: %@ %d MB, %d processes, %d of %d tabs loaded", step,
              Int(usage.used / 1_048_576), MemoryMeter.processCount(), loaded, tabs)
    }

    /// download: both files finished, numbered, with their content, and listed.
    private func checkDownloads(title: String) {
        guard title == config.expectedTitle else { return }
        MainActor.assumeIsolated {
            let manager = DownloadManager.shared
            manager.ensureWatching()
            let names = ["usun-download.txt", "usun-download (1).txt"]
            let urls = names.map { manager.folder.appendingPathComponent($0) }
            let contents = urls.map { try? String(contentsOf: $0, encoding: .utf8) }
            guard manager.active.isEmpty,
                  contents.allSatisfy({ $0 == "usun download smoke\n" }) else { return }
            let listed = Set(manager.files.map(\.name))
            if names.allSatisfy(listed.contains) {
                finish(ok: true)
            } else {
                manager.reload()  // listed on a later check
            }
        }
    }

    private func fail(_ problem: String) {
        NSLog("Usun smoke: %@", problem)
        finish(ok: false)
    }

    private func finish(ok: Bool) {
        guard !finished else { return }
        finished = true
        timer?.invalidate()
        // Only this window may be on screen: anything else is a stray popup. The devtools
        // run's DevTools window is expected (and checked above).
        let isDevToolsRun = [.devtools, .devtoolsDock].contains(config.scenario)
        let devToolsWindow = isDevToolsRun ? state.selected?.tab?.devToolsWindow : nil
        if isDevToolsRun, !ok, let tab = state.selected?.tab {
            let side = DevToolsDock(tab.devToolsDock)
            let problem = side.isDocked ? dockedProblem(tab, side: side) : undockedProblem(tab)
            NSLog("Usun smoke: DevTools (\(side), step \(dockStep)): \(problem ?? "fine")")
        }
        let strays = NSApp.windows.filter {
            $0.isVisible && $0 !== window && $0 !== devToolsWindow
                && !(config.scenario == .extensions && $0.title.hasPrefix("Extensions"))  // Chrome's window
        }
        if !strays.isEmpty {
            NSLog("Usun smoke: \(strays.count) unexpected window(s) open: \(strays.map { $0.frame })")
        }
        // A page run opens exactly one tab: popup.html's gesture-less popups must not add
        // any. Nor may DevTools count as a tab.
        let urls = state.list.all.map(\.url)
        let tabsOK = ![.page, .devtools, .devtoolsDock, .blocking, .download].contains(config.scenario) || urls.count == 1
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
        // Not from inside a callback: quit on a later run-loop turn.
        // Benchmarks sample memory while the app is still open (USUN_SMOKE_HOLD).
        DispatchQueue.main.asyncAfter(deadline: .now() + config.hold) {
            NSApp.terminate(nil)
        }
    }
}

/// The window's frames while it runs: each display refresh calls back on the main thread,
/// so a main thread busy for 80 ms shows as an 80 ms frame (bench-switch). Main thread only.
final class FrameMonitor: NSObject {
    struct Sample {
        /// How long the switch call itself took.
        let callTime: Double
        /// The longest time between two frames (from the call, so a blocking call counts).
        let longestFrame: Double
        /// Frames that took over 25 ms.
        let slowFrames: Int
    }

    private let view: NSView
    private var link: CADisplayLink?
    private var times: [CFTimeInterval] = []

    init(view: NSView) { self.view = view }

    func start() {
        times = [CACurrentMediaTime()]
        let link = view.displayLink(target: self, selector: #selector(frame))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func frame(_ link: CADisplayLink) {
        times.append(CACurrentMediaTime())
    }

    func stop(callTime: Double) -> Sample {
        link?.invalidate()
        link = nil
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }
        if ProcessInfo.processInfo.environment["USUN_BENCH_FRAMES"] != nil {
            NSLog("Usun bench frames: %@", gaps.map { String(format: "%.0f", $0 * 1000) }.joined(separator: " "))
        }
        return Sample(callTime: callTime, longestFrame: gaps.max() ?? 0,
                      slowFrames: gaps.filter { $0 > 0.025 }.count)
    }
}
