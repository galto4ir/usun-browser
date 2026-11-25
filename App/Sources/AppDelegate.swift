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
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Usun Browser could not open your profile"
        alert.informativeText = "The profile folder could not be opened:\n\(paths.profileDirectory(id: "personal").path)"
        alert.addButton(withTitle: "Quit")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        NSApp.terminate(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
