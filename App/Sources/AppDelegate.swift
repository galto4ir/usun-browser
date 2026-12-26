import AppKit
import SwiftUI
import UsunCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let paths: AppPaths
    private var profileManager: ProfileManager?
    /// The session all incognito windows share: made with the first, let go after the last.
    private var incognitoProfiles: ProfileManager?
    private var windowControllers: [BrowserWindowController] = []
    private var smokeRunner: SmokeRunner?
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    // The first window opens once both have happened, in either order.
    private var didFinishLaunching = false
    private var engineIsReady = false
    private var didOpenFirstWindow = false
    /// Links that came before the first window (one of them may have launched Usun).
    private var waitingLinks: [URL] = []
    private var canOpenLinks = false

    init(paths: AppPaths) {
        self.paths = paths
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make()
        didFinishLaunching = true
        openFirstWindowIfReady()
        WindowSnapshot.scheduleIfAsked()
    }

    /// Links clicked in other apps, and web page files opened with Usun: new tabs in the
    /// front window (never an incognito one), on the Profile it shows.
    func application(_ application: NSApplication, open urls: [URL]) {
        let links = urls.filter(IncomingLink.isAllowed)
        guard canOpenLinks else { return waitingLinks += links }
        guard !links.isEmpty, !UBEngine.isQuitting else { return }
        guard let controller = profileController() else { return }
        for link in links { controller.state.newTab(url: link) }
        guard !SmokeRunner.isConfigured, let window = controller.window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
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
        let isNewInstall = !FileManager.default.fileExists(atPath: paths.database.path)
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
        DevToolsSettings.shared.load(from: opened.store)
        do {
            try WelcomeState.launched(store: opened.store, isNewInstall: isNewInstall)
        } catch {
            NSLog("Usun: could not save the welcome state: %@", "\(error)")
        }
        do {
            try DefaultBrowserPrompt.launched(store: opened.store, isNewInstall: isNewInstall)
        } catch {
            NSLog("Usun: could not count this launch: %@", "\(error)")
        }
        SearchSettings.shared.load(from: opened.store)
        SidebarWidthSetting.shared.load(from: opened.store)
        PictureInPictureSettings.shared.load(from: opened.store)
        TabSleepSettings.shared.load(from: opened.store)
        PasswordController.shared.load(from: opened.store)
        PasswordController.shared.openSettings = { [weak self] in self?.showSettings(.passwords) }
        PermissionController.shared.load(from: opened.store)
        PermissionController.shared.context = { [weak self, weak profiles] in
            (ProfileRecord.isIncognito($0) ? self?.incognitoProfiles : profiles)?.context(for: $0)
        }
        PermissionController.shared.incognitoStore = { [weak self] in self?.incognitoProfiles?.store.permissions }
        PermissionController.shared.openSettings = { [weak self] in self?.showSettings(.privacy) }
        SiteNotifications.shared.findTab = { [weak self] id in
            self?.windowControllers.lazy.flatMap(\.session.allModels).first { $0.id == id }
        }
        SiteNotifications.shared.open = { [weak self] in self?.openNotifyingTab($0, profileID: $1, origin: $2) }
        SiteNotifications.shared.start()
        ExtensionController.shared.openURL = { [weak self] in self?.openTab($0, profileID: $1) }
        UBExtensionWindow.onStrayPage = { url, cachePath in
            ExtensionController.shared.openURL(url, URL(fileURLWithPath: cachePath).lastPathComponent)
        }
        startWatchingMemoryPressure()
        MainActor.assumeIsolated {
            TaskManagerWindowController.shared.model.liveTabs = { [weak self] in self?.liveTabs() ?? [] }
            DownloadManager.shared.start()
            UpdateChecker.shared.load(from: opened.store)
            DownloadManager.shared.openInNewTab = { [weak self] url, isIncognito in
                guard let self, let url = URL(string: url) else { return }
                if isIncognito { openIncognitoWindow(url: url) } else { openInProfileWindow(url) }
            }
        }
        // Before any tab exists: the engine must know the list and settings first.
        ContentBlockingSettings.shared.load(from: opened.store)
        do {
            try opened.store.history.prune(before: Date().addingTimeInterval(-HistoryStore.retention))
        } catch {
            NSLog("Usun: could not prune the history: %@", "\(error)")
        }
        // Site icons must not outlive the history: keep only those of pages still in a
        // profile's history or open in its tabs.
        for profile in profiles.profiles {
            do {
                let hosts = try opened.store.siteIconHosts(profileID: profile.id)
                try profiles.favicons?.removeIcons(keepingHosts: hosts, profileID: profile.id)
            } catch {
                NSLog("Usun: could not remove old site icons: %@", "\(error)")
            }
        }
        // Copies of another browser's files left by an import that was killed.
        ImportFiles.removeStaleCopies()
        // Folders of profiles deleted last time (Chromium had them open then).
        profiles.removeDeletedProfileFolders()
        profileManager = profiles
        // The crash log starts here; a crash last time is offered for a report below.
        let lastCrash = CrashReporter.shared.start(paths: paths)
        if let lastCrash { NSLog("Usun: the last run crashed: %@", lastCrash.logLine) }

        let smoke = SmokeConfig(environment: ProcessInfo.processInfo.environment)
        let restoring = [.sessionCheck, .profilesCheck, .importCheck, .splitViewCheck].contains(smoke?.scenario)
        guard let controller = openMainWindow(startURL: restoring ? nil : smoke?.url) else { return }
        if !SmokeRunner.isConfigured { NSApp.activate(ignoringOtherApps: true) }
        canOpenLinks = true
        let links = waitingLinks
        waitingLinks = []
        application(NSApp, open: links)

        // The first-launch welcome (smoke runs only in their welcome scenarios).
        let welcomeScenarios: [SmokeConfig.Scenario] = [.welcome, .welcomeFresh, .welcomeCheck]
        if WelcomeState.isPending(in: opened.store), smoke.map({ welcomeScenarios.contains($0.scenario) }) ?? true {
            presentImportFlow(on: controller, mode: .firstLaunch)
        }

        if let lastCrash, smoke == nil, !controller.isShowingCard {
            DispatchQueue.main.async { [weak controller] in
                guard let url = CrashReporter.shared.askToReport(lastCrash) else { return }
                controller?.state.newTab(url: url)
            }
        }
        if smoke == nil {
            // Once the window has settled, and not on top of anything else it asks.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak controller] in
                MainActor.assumeIsolated {
                    guard let self, let controller, let store = self.profileManager?.store, !UBEngine.isQuitting,
                          DefaultBrowserPrompt.isDue(in: store), DefaultBrowser.shared.isInstalled,
                          !DefaultBrowser.shared.isDefault, !controller.isShowingCard,
                          controller.window?.attachedSheet == nil else { return }
                    self.askToBeDefault(on: controller)
                }
            }
        }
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

    /// Asks in the window's corner whether Usun should be the default browser.
    @MainActor
    func askToBeDefault(on controller: BrowserWindowController) {
        guard let store = profileManager?.store else { return }
        do { try DefaultBrowserPrompt.asked(store: store) } catch {
            // It couldn't be remembered: rather not ask than ask at every launch.
            NSLog("Usun: could not save the default browser question: %@", "\(error)")
            return
        }
        controller.showDefaultBrowserCard()
    }

    /// Opens the window whose tabs (of every profile) are saved and restored, on the
    /// profile it showed last. `startURL` opens as a new tab (smoke tests).
    @discardableResult
    private func openMainWindow(startURL: URL? = nil) -> BrowserWindowController? {
        guard let profiles = profileManager else { return nil }
        TabDragTracker.shared.onDropOutside = { [weak self] id, state, point in
            self?.moveToNewWindow(id, from: state, at: point)
        }
        let id = profiles.lastUsedProfileID
        guard let session = WindowSession(
            profiles: profiles, isSaved: true, profileID: id,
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
    private func show(_ session: WindowSession, frame: NSRect? = nil) -> BrowserWindowController {
        let controller = BrowserWindowController(session: session)
        if let frame { controller.window?.setFrame(frame, display: false) }
        controller.onClose = { [weak self, weak controller] in
            self?.windowControllers.removeAll { $0 === controller }
            self?.endIncognitoIfUnused()
        }
        controller.onNewProfile = { [weak controller] in controller?.beginCreatingProfile() }
        controller.onCreateProfile = { [weak self, weak controller] name, icon, color, theme in
            self?.saveProfile(nil, name: name, icon: icon, color: color, theme: theme, in: controller)
        }
        controller.onEditProfile = { [weak self, weak controller] id in
            guard let self, let controller, let record = self.profileManager?.profile(id) else { return }
            controller.beginEditingProfile(record)
        }
        controller.onSaveProfile = { [weak self, weak controller] id, name, icon, color, theme in
            guard let self, let record = self.profileManager?.profile(id) else { return }
            self.saveProfile(record, name: name, icon: icon, color: color, theme: theme, in: controller)
        }
        controller.onDeleteProfile = { [weak self, weak controller] id in
            self?.confirmDeleteProfile(id, in: controller)
        }
        windowControllers.append(controller)
        controller.showWindow(nil)
        return controller
    }

    /// A website's notification was clicked: shows its tab, or its site if the tab is gone.
    private func openNotifyingTab(_ model: TabViewModel?, profileID: String, origin: String) {
        if !SmokeRunner.isConfigured { NSApp.activate(ignoringOtherApps: true) }
        if let model, windowControllers.contains(where: { $0.showNotifyingTab(model) }) { return }
        openTab(origin, profileID: profileID)
    }

    /// Opens `address` in a new tab of that profile, in the window used last.
    private func openTab(_ address: String, profileID: String) {
        guard let controller = profileController(), let url = URL(string: address),
              controller.session.switchTo(profileID, requestsCommandBar: false) else { return }
        if !SmokeRunner.isConfigured { controller.window?.makeKeyAndOrderFront(nil) }
        controller.session.current.newTab(url: url)
    }

    /// Usun Browser › Extensions: the Web Store, or chrome://extensions, for the shown profile.
    @objc func usunShowExtensionStore(_ sender: Any?) {
        guard let state = profileController()?.session.current else { return }
        ExtensionController.shared.showStore(profileID: state.profileRecord.id)
    }

    @objc func usunManageExtensions(_ sender: Any?) {
        guard let state = profileController()?.session.current else { return }
        ExtensionController.shared.showManager(state.profile, profileID: state.profileRecord.id)
    }

    /// Every loaded tab of every window, with its profile's name (the Task Manager's list).
    private func liveTabs() -> [TaskManagerModel.LiveTab] {
        windowControllers.flatMap { controller in
            controller.session.states.values.flatMap { state in
                state.models.values.filter(\.isLoaded).map {
                    TaskManagerModel.LiveTab(model: $0, profileName: state.profileRecord.name)
                }
            }
        }
    }

    /// Help › Show Crash Log.
    @objc func usunShowCrashLog(_ sender: Any?) {
        CrashReporter.shared.revealLog()
    }

    @objc func usunShowTaskManager(_ sender: Any?) {
        MainActor.assumeIsolated { TaskManagerWindowController.shared.show() }
    }

    /// The window the user is working in: the key window, or the window a key sheet
    /// (the profile editor, an alert) or child window (the welcome card) is attached to;
    /// else (no window, or another kind: the Task Manager) the main window, else the first.
    private var keyController: BrowserWindowController? {
        let key = NSApp.keyWindow
        let window = key?.sheetParent ?? key?.parent ?? key ?? NSApp.mainWindow
        return (window?.windowController as? BrowserWindowController)
            ?? (NSApp.mainWindow?.windowController as? BrowserWindowController)
            ?? windowControllers.first
    }

    /// ⌥⌘I while a DevTools window is key (no browser window is in the responder chain
    /// then): closes it, so the shortcut toggles from either window.
    @objc func usunToggleDevTools(_ sender: Any?) {
        guard let window = NSApp.keyWindow, window.identifier?.rawValue == UBTab.devToolsWindowIdentifier
        else { return }
        window.performClose(sender)
    }

    /// The tab whose undocked DevTools window is key (no browser window is in the
    /// responder chain then, so the Developer menu's dock items come here).
    private var tabOfKeyDevToolsWindow: UBTab? {
        guard let window = NSApp.keyWindow, window.identifier?.rawValue == UBTab.devToolsWindowIdentifier
        else { return nil }
        for controller in windowControllers {
            for model in controller.session.allModels where model.tab?.devToolsWindow === window {
                return model.tab
            }
        }
        return nil
    }

    /// Dock to Right / Bottom / Left from a DevTools window.
    @objc func usunDockDevTools(_ sender: NSMenuItem) {
        guard DevToolsDock.allCases.indices.contains(sender.tag) else { return }
        let dock = DevToolsDock.allCases[sender.tag]
        DevToolsSettings.shared.choose(dock)
        tabOfKeyDevToolsWindow?.moveDevTools(to: dock.engineDock)
    }

    /// ⌥⇧⌘D from a DevTools window: docks it again, on the last side.
    @objc func usunToggleDevToolsDock(_ sender: Any?) {
        if let tab = tabOfKeyDevToolsWindow { BrowserWindowController.toggleDock(of: tab) }
    }

    /// ⌘N: brings back the main window (with its saved tabs) if it was closed; otherwise
    /// opens an extra window on the current profile: the same favorites, pinned links and
    /// folders, and one new tab (its Today tabs aren't saved).
    @objc func usunNewWindow(_ sender: Any?) {
        guard let profiles = profileManager, !UBEngine.isQuitting else { return }
        if !windowControllers.contains(where: { $0.session.isSaved }) {
            openMainWindow()
            return
        }
        let shown = keyController.flatMap { $0.session.isIncognito ? nil : $0.session.current.profileRecord.id }
        openWindow(profileID: shown ?? profiles.lastUsedProfileID)
    }

    /// ⇧⌘N: another window of the incognito session, which starts with the first one.
    @objc func usunNewIncognitoWindow(_ sender: Any?) { openIncognitoWindow() }

    func openIncognitoWindow(url: URL? = nil) {
        guard profileManager != nil, !UBEngine.isQuitting else { return }
        endIncognitoIfUnused()  // the last window may have closed a moment ago
        do {
            let profiles = try incognitoProfiles ?? ProfileManager(incognito: ())
            guard let session = WindowSession(profiles: profiles, isSaved: false,
                                              profileID: ProfileRecord.incognito.id) else {
                return showWarning("Incognito isn’t available", detail: "Chromium could not start an incognito session.")
            }
            incognitoProfiles = profiles
            show(session)
            session.showFirstProfile(startURL: url)
        } catch {
            showWarning("Incognito isn’t available", detail: "\(error)")
        }
    }

    /// No incognito window is left: lets go of the session's store and Chromium context, and
    /// with them its cookies, storage, cache and answers. (Its tabs still closing hold the
    /// context a moment longer; a new window gets another one.)
    private func endIncognitoIfUnused() {
        guard let ending = incognitoProfiles,
              !windowControllers.contains(where: { $0.session.isIncognito && !$0.session.current.isShuttingDown })
        else { return }
        MainActor.assumeIsolated { DownloadManager.shared.forgetIncognito() }
        incognitoProfiles = nil
        ending.tearDown()
    }

    /// Opens `url` in a window with the user's Profiles, in front.
    func openInProfileWindow(_ url: URL) {
        guard let controller = profileController() else { return }
        controller.state.newTab(url: url)
        if !SmokeRunner.isConfigured { controller.window?.makeKeyAndOrderFront(nil) }
    }

    /// An extra window on that profile, with a new tab on `url` (nil: a blank one).
    func openWindow(profileID: String, url: URL? = nil) {
        if ProfileRecord.isIncognito(profileID) { return openIncognitoWindow(url: url) }
        guard let profiles = profileManager, !UBEngine.isQuitting,
              let session = WindowSession(profiles: profiles, isSaved: false, profileID: profileID) else { return }
        show(session)
        session.showFirstProfile(startURL: url)
    }

    /// Gives tab `id` of `state` a window of its own, on the same Profile (or incognito
    /// session). Its page moves as it is, without loading again. `point`: where it was
    /// dropped on the screen; nil: beside its old window.
    @discardableResult
    func moveToNewWindow(_ id: String, from state: WindowState, at point: NSPoint? = nil) -> BrowserWindowController? {
        let profileID = state.profileRecord.id
        guard !UBEngine.isQuitting, state.canMoveToNewWindow(id),
              let profiles = ProfileRecord.isIncognito(profileID) ? incognitoProfiles : profileManager,
              let session = WindowSession(profiles: profiles, isSaved: false, profileID: profileID),
              let model = state.handOver(id) else { return nil }
        let old = windowControllers.first { $0.session.states[profileID] === state }?.window
        let controller = show(session, frame: old.flatMap { Self.frame(besides: $0, at: point) })
        session.showFirstProfile(moving: model)
        session.current.onPageFocusRequest?()
        return controller
    }

    /// A new window's frame: the old one's size, its sidebar under `point`, on that screen.
    private static func frame(besides old: NSWindow, at point: NSPoint?) -> NSRect? {
        let isFullScreen = old.styleMask.contains(.fullScreen)
        guard !isFullScreen || point != nil else { return nil }
        let corner = point.map { NSPoint(x: $0.x - 100, y: $0.y + 60) }
            ?? NSPoint(x: old.frame.minX + 24, y: old.frame.maxY - 24)
        let screen = point.flatMap { point in NSScreen.screens.first { $0.frame.contains(point) } } ?? old.screen
        guard let area = screen?.visibleFrame else { return nil }
        let size = NSSize(width: min(old.frame.width, area.width), height: min(old.frame.height, area.height))
        return NSRect(x: min(max(corner.x, area.minX), area.maxX - size.width),
                      y: min(max(corner.y - size.height, area.minY), area.maxY - size.height),
                      width: size.width, height: size.height)
    }

    /// Before quitting: Today tabs moved out of the main window go back to it, to be saved.
    func returnMovedTabs() {
        guard let profiles = profileManager else { return }
        for controller in windowControllers where !controller.session.isSaved && !controller.session.isIncognito {
            for (profileID, state) in controller.session.states where !state.isShuttingDown {
                profiles.sidebars.returnToMain(state.tabsForMainWindow, profileID: profileID)
            }
        }
    }

    /// Usun Browser › Settings… (⌘,).
    @objc func usunShowSettings(_ sender: Any?) {
        showSettings()
    }

    /// The Settings window, on `section` if given. Its actions reach the browser window
    /// the user was in (the key one before Settings, else the main or the first one).
    func showSettings(_ section: SettingsSection? = nil) {
        let settings = SettingsWindowController.shared
        settings.model.actions = SettingsWindowController.Actions(
            openURL: { [weak self] url in
                guard let controller = self?.profileController(), let target = URL(string: url) else { return }
                if InternalPage(url: url) == .history {
                    controller.usunShowHistory(nil)
                } else {
                    controller.state.newTab(url: target)
                }
                controller.window?.makeKeyAndOrderFront(nil)
            },
            importBrowser: { [weak self] in
                guard let self, self.canImport, let controller = self.profileController() else { return }
                controller.window?.makeKeyAndOrderFront(nil)
                self.presentImportFlow(on: controller, mode: .menu)
            },
            showHistory: { [weak self] in
                guard let controller = self?.profileController() else { return }
                controller.window?.makeKeyAndOrderFront(nil)
                controller.usunShowHistory(nil)
            },
            clearHistory: { [weak self] in
                guard let controller = self?.profileController() else { return }
                controller.window?.makeKeyAndOrderFront(nil)
                controller.confirmClearHistory()
            },
            newProfile: { [weak self] in
                guard let controller = self?.profileController() else { return }
                controller.window?.makeKeyAndOrderFront(nil)
                controller.beginCreatingProfile()
            },
            editProfile: { [weak self] id in
                guard let controller = self?.profileController(), let record = self?.profileManager?.profile(id) else { return }
                controller.window?.makeKeyAndOrderFront(nil)
                controller.beginEditingProfile(record)
            },
            showTaskManager: { MainActor.assumeIsolated { TaskManagerWindowController.shared.show() } },
            showCrashLog: { CrashReporter.shared.revealLog() },
            reloadPage: { [weak self] in self?.frontController?.state.selected?.tab?.reload() },
            profiles: { [weak self] in self?.profileManager }
        )
        settings.show(section)
    }

    /// The frontmost window with the user's Profiles, for whatever belongs to one (Settings,
    /// links from other apps, notifications). With only incognito windows, or none, open:
    /// the main window, opened again.
    private func profileController() -> BrowserWindowController? {
        NSApp.orderedWindows.lazy.compactMap { $0.windowController as? BrowserWindowController }
            .first { !$0.session.isIncognito && !$0.session.current.isShuttingDown }
            ?? windowControllers.first { !$0.session.isIncognito && !$0.session.current.isShuttingDown }
            ?? openMainWindow()
    }

    /// The frontmost window, incognito or not.
    private var frontController: BrowserWindowController? {
        NSApp.orderedWindows.lazy.compactMap { $0.windowController as? BrowserWindowController }.first
            ?? windowControllers.first
    }

    /// macOS says memory is short: background tabs sleep now instead of on the timer. A
    /// warning sleeps those idle for 5 minutes, critical sleeps every one; the tabs on
    /// screen, playing sound, in picture-in-picture or kept awake stay.
    private func startWatchingMemoryPressure() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            guard let self, let event = source?.data else { return }
            let critical = event.contains(.critical)
            NSLog("Usun: memory pressure (%@): putting background tabs to sleep", critical ? "critical" : "warning")
            self.relieveMemory(critical: critical)
        }
        source.resume()
        memoryPressureSource = source
    }

    /// Puts background tabs of every window and profile to sleep (memory pressure).
    func relieveMemory(critical: Bool, completion: (() -> Void)? = nil) {
        let group = DispatchGroup()
        for controller in windowControllers {
            for state in controller.session.states.values {
                group.enter()
                state.sleepIdleTabs(interval: critical ? 0 : TabSleeper.pressureInterval) { group.leave() }
            }
        }
        group.notify(queue: .main) { completion?() }
    }

    // MARK: Profiles

    @objc func usunNewProfile(_ sender: Any?) {
        guard let controller = keyController, !controller.session.isIncognito else { return }
        controller.beginCreatingProfile()
    }

    @objc func usunEditProfile(_ sender: Any?) {
        guard let controller = keyController,
              let record = profileManager?.profile(controller.session.current.profileRecord.id) else { return }
        controller.beginEditingProfile(record)
    }

    @objc func usunDeleteProfile(_ sender: Any?) {
        guard let controller = keyController, !controller.session.isIncognito else { return }
        confirmDeleteProfile(controller.session.current.profileRecord.id, in: controller)
    }

    // MARK: Import

    /// File › Import from Another Browser…
    @objc func usunImport(_ sender: Any?) {
        guard let controller = keyController, !controller.session.isIncognito else { return }
        presentImportFlow(on: controller, mode: .menu)
    }

    /// The welcome or import card, while one is open (only one in the app at a time).
    /// Released only through `onClose`, which clears the window's `isShowingCard`.
    private var importCard: WelcomePanelController?

    /// The open card's model (smoke tests drive it).
    var currentImportFlow: ImportFlowModel? { importCard?.model }

    /// Whether File › Import can start one: no card is open and no import runs.
    private var canImport: Bool { importCard == nil && ImportController.current == nil }

    /// Shows the welcome (first launch) or import (File › Import) card over the controller's
    /// window. Finishing it closes it, shows the first imported Profile if it still exists,
    /// and, at first launch, marks the welcome as done. While it is shown, the window's menu
    /// items are off (`BrowserWindowController.isShowingCard`).
    private func presentImportFlow(on controller: BrowserWindowController, mode: ImportFlowModel.Mode) {
        guard let profiles = profileManager, let window = controller.window, window.attachedSheet == nil,
              canImport, !UBEngine.isQuitting else { return }
        let model = ImportFlowModel(controller: ImportController(profiles: profiles), mode: mode)
        if mode == .firstLaunch {
            // Make it yours (a fresh start) styles the window's Profile.
            model.yours = controller.state.profileRecord
            model.onPersonalize = { [weak self] record in
                do { try self?.profileManager?.update(record) } catch {
                    NSLog("Usun: could not save the Profile: %@", "\(error)")
                }
            }
        }
        let card = WelcomePanelController(model: model, parent: window)
        card.onClose = { [weak self, weak card, weak controller] in
            controller?.isShowingCard = false
            if let self, self.importCard === card { self.importCard = nil }
        }
        model.onFinish = { [weak self, weak card, weak controller] firstProfileID in
            if mode == .firstLaunch, let store = self?.profileManager?.store {
                do { try WelcomeState.clear(store: store) } catch {
                    NSLog("Usun: could not save the welcome state: %@", "\(error)")
                }
            }
            card?.closeWithHello()
            // The user may have deleted it meanwhile (the browser behind the hello is ready).
            guard let firstProfileID, self?.profileManager?.profile(firstProfileID) != nil else { return }
            controller?.switchProfile(to: firstProfileID)
        }
        importCard = card
        controller.isShowingCard = true
        card.show()
    }

    /// Whether the key window can take a profile action: no sheet or card covers it.
    private var keyWindowIsFree: Bool {
        guard let controller = keyController else { return true }
        return controller.window?.attachedSheet == nil && !controller.isShowingCard
    }

    /// Profiles, extensions and importing don't exist in an incognito window.
    private var incognitoIsKey: Bool { keyController?.session.isIncognito ?? false }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(usunImport(_:)):
            return !incognitoIsKey && keyController?.window?.attachedSheet == nil && canImport
        case #selector(usunShowExtensionStore(_:)), #selector(usunManageExtensions(_:)):
            return !incognitoIsKey
        case #selector(usunNewProfile(_:)), #selector(usunEditProfile(_:)):
            return keyWindowIsFree && !incognitoIsKey
        case #selector(usunDeleteProfile(_:)):
            return keyWindowIsFree && !incognitoIsKey && (profileManager?.profiles.count ?? 0) > 1
        case #selector(usunDockDevTools(_:)):
            BrowserWindowController.validateDockItem(item, tab: tabOfKeyDevToolsWindow)
            return true
        case #selector(usunToggleDevToolsDock(_:)):
            return tabOfKeyDevToolsWindow != nil
        case #selector(usunToggleDevTools(_:)):
            let isDevTools = NSApp.keyWindow?.identifier?.rawValue == UBTab.devToolsWindowIdentifier
            item.state = isDevTools ? .on : .off
            return isDevTools
        default:
            return true
        }
    }

    private func saveProfile(
        _ record: ProfileRecord?, name: String, icon: String, color: String, theme: ProfileTheme,
        in controller: BrowserWindowController?
    ) {
        guard let profiles = profileManager else { return }
        do {
            if var record {
                record.name = name
                record.icon = icon
                record.color = color
                record.theme = theme
                try profiles.update(record)
            } else {
                let created = try profiles.create(name: name, icon: icon, color: color, theme: theme)
                controller?.switchProfile(to: created.id)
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

    /// Deletes the profile from the store; only then closes its tabs in every window
    /// (without saving). If the store refuses, nothing changes. A window that showed it
    /// and can't show any other profile closes (the main window: a fatal alert, then quit).
    private func deleteProfile(_ id: String) {
        guard let profiles = profileManager, profiles.profiles.count > 1 else { return }
        do {
            try profiles.delete(id)
        } catch {
            showWarning("The profile could not be deleted", detail: "\(error)")
            return
        }
        var stranded: [BrowserWindowController] = []
        for controller in windowControllers {
            var stillShowsAProfile = true
            withAnimation(.easeInOut(duration: 0.25)) {
                stillShowsAProfile = controller.session.removeProfile(id)
            }
            if !stillShowsAProfile { stranded.append(controller) }
        }
        if stranded.contains(where: { $0.session.isSaved }) {
            showFatalAlert(
                "Usun Browser could not open another profile",
                detail: "The profile was deleted, but no other profile's folder could be opened:\n"
                    + paths.profilesDirectory.path
            )
            return
        }
        for controller in stranded {
            controller.close()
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
        let running = UBDownloads.shared.activeCount
        if running > 0, !SmokeRunner.isConfigured {
            let alert = NSAlert()
            alert.messageText = running == 1 ? "A download is still running" : "\(running) downloads are still running"
            alert.informativeText = "Quitting cancels \(running == 1 ? "it" : "them")."
            alert.addButton(withTitle: running == 1 ? "Cancel Download and Quit" : "Cancel Downloads and Quit")
            alert.addButton(withTitle: "Keep Downloading")
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        }
        UBDownloads.shared.cancelAll()
        returnMovedTabs()
        for controller in windowControllers {
            controller.profileMenu.commitOpenThemeEditor()
            controller.session.shutDown()
        }
        return .terminateNow
    }

    /// Called by main.swift after the message loop ends and before CEF shuts down:
    /// everything that holds a browser or request context must be gone by then.
    func tearDown() {
        // A running import makes no new step (or engine context) from here on.
        ImportController.current?.cancel()
        smokeRunner = nil
        for controller in windowControllers {
            controller.onClose = nil
            controller.close()
        }
        windowControllers.removeAll()
        incognitoProfiles?.tearDown()
        incognitoProfiles = nil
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
