import AppKit
import UsunCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let paths: AppPaths
    private let resolver = AddressResolver(searchEngine: .google)
    private var store: BrowserStore?
    private var profileRecord: ProfileRecord?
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
        let record: ProfileRecord
        do {
            opened = try BrowserStore.open(at: paths.database)
            record = try opened.store.profilesCreatingDefault()[0]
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
        store = opened.store
        profileRecord = record

        // Plan 2B switches between several profiles; for now the first one.
        guard let profile = UBProfileContext(cachePath: paths.profileDirectory(id: record.id).path) else {
            // Never fall back to an in-memory profile: the user would lose everything they do.
            showFatalAlert(
                "Usun Browser could not open your profile",
                detail: "The profile folder could not be opened:\n\(paths.profileDirectory(id: record.id).path)"
            )
            return
        }
        self.profile = profile

        let smoke = SmokeConfig(environment: ProcessInfo.processInfo.environment)
        let startURL = smoke?.scenario == .sessionCheck ? nil : smoke?.url
        guard let controller = openMainWindow(startURL: startURL) else { return }
        NSApp.activate(ignoringOtherApps: true)

        if let backup = opened.backup {
            showWarning(
                "Your saved tabs could not be read",
                detail: "They were reset. The damaged file was kept as \(backup.lastPathComponent)\n"
                    + "in \(backup.deletingLastPathComponent().path)."
            )
        }
        if let smoke {
            let runner = SmokeRunner(config: smoke, state: controller.state, window: controller.window)
            smokeRunner = runner
            runner.start()
        }
    }

    /// Opens the window whose tabs are saved and restored. `startURL` opens as a new tab
    /// (smoke tests); otherwise an empty session gets one blank tab ready for typing.
    /// If the saved tabs can't be read, the window opens without saving (so the session
    /// is never overwritten) and says so.
    @discardableResult
    private func openMainWindow(startURL: URL? = nil) -> BrowserWindowController? {
        guard let store, let profileRecord, let profile else { return nil }
        let restored: [TabRecord]
        var windowStore: BrowserStore? = store
        do {
            restored = try store.openTabs(profileID: profileRecord.id)
        } catch {
            NSLog("Usun: could not read the saved tabs: %@", "\(error)")
            restored = []
            windowStore = nil
            showWarning(
                "Your saved tabs could not be read; they are left untouched",
                detail: "Tabs you open in this window won't be saved.\n\(error)"
            )
        }
        // Only a preference: a failed read just selects the first tab.
        let selected = windowStore == nil
            ? nil : (try? store.setting(SettingKey.selectedTab(profileID: profileRecord.id))) ?? nil
        let state = WindowState(
            profileRecord: profileRecord, profile: profile, store: windowStore, resolver: resolver,
            restoredTabs: restored, selectedID: selected
        )
        let controller = show(state)
        state.showInitialTab()
        if let startURL {
            state.newTab(url: startURL)
        } else if state.list.isEmpty {
            state.newTabForTyping()
        }
        if let tab = state.selected?.tab, tab.isClosed {
            // CEF could not create the browser: the window would stay blank forever.
            showFatalAlert(
                "Usun Browser could not open a browser tab",
                detail: "Chromium could not create a browser. See the log for details:\n\(paths.cefLog.path)"
            )
            return nil
        }
        state.startArchiving()
        return controller
    }

    @discardableResult
    private func show(_ state: WindowState) -> BrowserWindowController {
        let controller = BrowserWindowController(state: state)
        controller.onClose = { [weak self, weak controller] in
            self?.windowControllers.removeAll { $0 === controller }
        }
        windowControllers.append(controller)
        controller.showWindow(nil)
        return controller
    }

    /// ⌘N: brings back the main window (with its saved tabs) if it was closed; otherwise
    /// opens an extra window with one new tab. Extra windows are not saved.
    @objc func usunNewWindow(_ sender: Any?) {
        guard let profileRecord, let profile, !UBEngine.isQuitting else { return }
        if !windowControllers.contains(where: { $0.state.isSaved }) {
            openMainWindow()
            return
        }
        let state = WindowState(profileRecord: profileRecord, profile: profile, store: nil, resolver: resolver)
        show(state)
        state.showInitialTab()
        state.newTabForTyping()
    }

    /// Another launch with the same data folder was handed to this instance: come forward.
    func bringToFront() {
        NSApp.activate(ignoringOtherApps: true)
        windowControllers.first?.window?.makeKeyAndOrderFront(nil)
    }

    /// Asked by UBApplication before quitting: save every window's tabs now, before
    /// UBEngine closes the browsers (closing must not change the saved session).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for controller in windowControllers {
            controller.state.shutDown()
        }
        return .terminateNow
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
        store = nil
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
