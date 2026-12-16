import AppKit

/// For development: with USUN_SNAPSHOT=<path.png> set, saves a picture of the first
/// window's content 4 s after launch (the app draws it itself, so no screen-recording
/// permission is needed). Pages drawn by Chromium may come out blank.
enum WindowSnapshot {
    static func scheduleIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["USUN_SNAPSHOT"], !path.isEmpty else { return }
        // 1: the hidden sidebar slid out over the page; 2: the same after a profile switch
        // made while it was hidden.
        if let reveal = ProcessInfo.processInfo.environment["USUN_SNAPSHOT_REVEAL"], reveal == "1" || reveal == "2" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                (NSApp.windows.first(where: { $0.isVisible })?.windowController as? BrowserWindowController)?
                    .revealSidebarForTesting(switchingProfile: reveal == "2")
            }
        }
        // "create": "Create a Profile" open in the sidebar.
        if ProcessInfo.processInfo.environment["USUN_SNAPSHOT_REVEAL"] == "create" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                guard let controller = NSApp.windows.first(where: { $0.isVisible })?.windowController
                    as? BrowserWindowController else { return }
                controller.beginCreatingProfile()
                controller.profileCreator.name = "Work"
                controller.profileCreator.showingTheme = true
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            save(to: path)
        }
    }

    /// The first visible window's content now, as a PNG at `path`.
    static func save(to path: String) {
        guard let view = NSApp.windows.first(where: { $0.isVisible })?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
