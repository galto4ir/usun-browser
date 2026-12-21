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
        // "create": "Create a Profile" open in the sidebar; "theme": with its theme picker
        // open too (saved beside the picture as <path>-popover.png).
        let reveal = ProcessInfo.processInfo.environment["USUN_SNAPSHOT_REVEAL"]
        if reveal == "create" || reveal == "theme" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                guard let controller = NSApp.windows.first(where: { $0.isVisible })?.windowController
                    as? BrowserWindowController else { return }
                controller.beginCreatingProfile()
                controller.profileCreator.name = "Work"
                if reveal == "theme" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { controller.profileCreator.showingTheme = true }
                }
            }
        }
        // "library" / "media": the Library open on Downloads (with a made-up running download)
        // or on Media.
        if reveal == "library" || reveal == "media" || reveal == "suggest" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                guard let controller = NSApp.windows.first(where: { $0.isVisible })?.windowController
                    as? BrowserWindowController else { return }
                MainActor.assumeIsolated {
                    if reveal == "library" { DownloadManager.shared.addPreviewDownload() }
                    controller.library.open(reveal == "media" ? .media : reveal == "suggest" ? .suggest : .downloads)
                }
            }
        }
        // "peek": the newest downloads, as when the Library button is hovered.
        if reveal == "peek" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                guard let controller = NSApp.windows.first(where: { $0.isVisible })?.windowController
                    as? BrowserWindowController else { return }
                MainActor.assumeIsolated { controller.library.hoverButton(true) }
            }
        }
        // "tasks": the Task Manager, saved as <path>-tasks.png.
        if reveal == "tasks" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                MainActor.assumeIsolated { TaskManagerWindowController.shared.show() }
            }
        }
        // "settings" or "settings-<section>": the Settings window, saved as <path>-settings.png.
        if let reveal, reveal.hasPrefix("settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                let section = SettingsSection(rawValue: String(reveal.dropFirst("settings-".count)))
                (NSApp.delegate as? AppDelegate)?.showSettings(section ?? .general)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            if let reveal, reveal.hasPrefix("settings"),
               let view = SettingsWindowController.shared.window?.contentView,
               let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                let url = URL(fileURLWithPath: (path as NSString).deletingPathExtension + "-settings.png")
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
            }
            if reveal == "tasks", let view = MainActor.assumeIsolated({ TaskManagerWindowController.shared.window?.contentView }),
               let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                let url = URL(fileURLWithPath: (path as NSString).deletingPathExtension + "-tasks.png")
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
            }
            save(to: path)
            // A popover is a window of its own.
            if let popover = NSApp.windows.first(where: { $0.isVisible && $0.className.contains("Popover") }),
               let view = popover.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                let url = URL(fileURLWithPath: (path as NSString).deletingPathExtension + "-popover.png")
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
            }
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
