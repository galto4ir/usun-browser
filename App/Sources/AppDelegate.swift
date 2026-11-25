import AppKit
import UsunCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let paths: AppPaths
    private var profile: UBProfileContext?
    private var windowControllers: [BrowserWindowController] = []
    private var smokeRunner: SmokeRunner?

    init(paths: AppPaths) {
        self.paths = paths
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make()
    }

    /// Called by UBEngine once CEF's context is ready; only now may tabs be created.
    func engineDidBecomeReady() {
        // Plan 2 replaces this single profile with the ProfileStore.
        // Not "default": Chromium keeps its own "Default" profile in the same folder,
        // and APFS is case-insensitive (AppPaths.isValidProfileID rejects it).
        let profile = UBProfileContext(cachePath: paths.profileDirectory(id: "personal").path)
        self.profile = profile

        let smoke = SmokeConfig(environment: ProcessInfo.processInfo.environment)
        let startURL = smoke?.url ?? URL(string: "https://www.google.com")!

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

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
