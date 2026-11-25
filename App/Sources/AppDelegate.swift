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
