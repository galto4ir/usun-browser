import AppKit
import UsunCore

/// The menu bar. Shortcuts follow Usun Terminal where they overlap (⌘T, ⌘W, ⌘1–9,
/// ⌘⇧[ / ⌘⇧], ⌃Tab, and the Profile menu's ⌥⌘N, ⇧⌘, ⌥⌘1–9 and ⌥⌘↑ / ⌥⌘↓) and
/// browser conventions elsewhere (⇧⌘N, ⌘L, ⌘[ / ⌘], ⌘⇧T, ⌥⌘I, ⌥⌘U, ⌘⇧D, ⇧⌘B).
enum MainMenu {
    static func make() -> NSMenu {
        let main = NSMenu()

        let app = submenu(in: main, title: "Usun Browser")
        app.addItem(item("About Usun Browser", #selector(AppDelegate.showAbout(_:)), ""))
        app.addItem(.separator())
        // Search engine, passwords, ad blocking, sleeping tabs, picture in picture, DevTools…
        app.addItem(item("Settings…", #selector(AppDelegate.usunShowSettings(_:)), ","))
        app.addItem(item("Chrome Web Store", #selector(AppDelegate.usunShowExtensionStore(_:)), ""))
        app.addItem(item("Manage Extensions", #selector(AppDelegate.usunManageExtensions(_:)), ""))
        app.addItem(.separator())
        app.addItem(item("Hide Usun Browser", #selector(NSApplication.hide(_:)), "h"))
        app.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        app.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:)), ""))
        app.addItem(.separator())
        app.addItem(item("Quit Usun Browser", #selector(NSApplication.terminate(_:)), "q"))

        let file = submenu(in: main, title: "File")
        file.addItem(item("New Tab", #selector(BrowserWindowController.usunNewTab(_:)), "t"))
        file.addItem(item("New Window", #selector(AppDelegate.usunNewWindow(_:)), "n"))
        file.addItem(item("New Incognito Window", #selector(AppDelegate.usunNewIncognitoWindow(_:)), "n", [.command, .shift]))
        file.addItem(item("Reopen Closed Tab", #selector(BrowserWindowController.usunReopenClosedTab(_:)), "t", [.command, .shift]))
        file.addItem(item("Open Location…", #selector(BrowserWindowController.usunOpenLocation(_:)), "l"))
        file.addItem(.separator())
        file.addItem(item("Import from Another Browser…", #selector(AppDelegate.usunImport(_:)), ""))
        file.addItem(.separator())
        file.addItem(item("Close Tab", #selector(BrowserWindowController.usunCloseTab(_:)), "w"))
        file.addItem(item("Close Window", #selector(NSWindow.performClose(_:)), "w", [.command, .shift]))

        let edit = submenu(in: main, title: "Edit")
        edit.addItem(item("Undo", Selector(("undo:")), "z"))
        edit.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
        edit.addItem(.separator())
        edit.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        edit.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        edit.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        edit.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        edit.addItem(.separator())
        edit.addItem(item("Find in Page…", #selector(BrowserWindowController.usunFind(_:)), "f"))
        edit.addItem(item("Find Next", #selector(BrowserWindowController.usunFindNext(_:)), "g"))
        edit.addItem(item("Find Previous", #selector(BrowserWindowController.usunFindPrevious(_:)), "g", [.command, .shift]))

        let view = submenu(in: main, title: "View")
        view.addItem(item("Hide Sidebar", #selector(BrowserWindowController.usunToggleSidebar(_:)), "s"))
        view.addItem(.separator())
        view.addItem(item("Split Right", #selector(BrowserWindowController.usunSplitRight(_:)), "d"))
        view.addItem(item("Split Down", #selector(BrowserWindowController.usunSplitDown(_:)), "d", [.command, .shift]))
        view.addItem(item("Focus Previous Pane", #selector(BrowserWindowController.usunFocusPreviousPane(_:)),
                          arrowKey(NSLeftArrowFunctionKey), [.command, .option]))
        view.addItem(item("Focus Next Pane", #selector(BrowserWindowController.usunFocusNextPane(_:)),
                          arrowKey(NSRightArrowFunctionKey), [.command, .option]))
        view.addItem(item("Separate Tabs", #selector(BrowserWindowController.usunSeparateTabs(_:)), ""))
        view.addItem(.separator())
        view.addItem(item("Reload Page", #selector(BrowserWindowController.usunReload(_:)), "r"))
        view.addItem(item("Back", #selector(BrowserWindowController.usunGoBack(_:)), "["))
        view.addItem(item("Forward", #selector(BrowserWindowController.usunGoForward(_:)), "]"))
        view.addItem(.separator())
        view.addItem(item("Zoom In", #selector(BrowserWindowController.usunZoomIn(_:)), "="))
        // ⌘+ as well (⇧= on most keyboards), as in other browsers.
        view.addItem(hidden(item("Zoom In", #selector(BrowserWindowController.usunZoomIn(_:)), "+")))
        view.addItem(item("Zoom Out", #selector(BrowserWindowController.usunZoomOut(_:)), "-"))
        view.addItem(item("Actual Size", #selector(BrowserWindowController.usunResetZoom(_:)), "0"))
        view.addItem(.separator())
        // ⇧⌘2, as in Arc: beside macOS's own ⇧⌘3, ⇧⌘4 and ⇧⌘5.
        view.addItem(item("Capture Area…", #selector(BrowserWindowController.usunCapturePage(_:)), "2", [.command, .shift]))
        view.addItem(item("Capture Full Page", #selector(BrowserWindowController.usunCaptureFullPage(_:)), ""))
        view.addItem(.separator())
        let developer = NSMenu(title: "Developer")
        // While a DevTools window is key, AppDelegate's usunToggleDevTools(_:) closes it.
        developer.addItem(item("Inspect", #selector(BrowserWindowController.usunToggleDevTools(_:)), "i", [.command, .option]))
        developer.addItem(item("View Source", #selector(BrowserWindowController.usunViewSource(_:)), "u", [.command, .option]))
        developer.addItem(.separator())
        // Tags are DevToolsDock.allCases indices. From a DevTools window, AppDelegate's
        // versions of these act on that window's DevTools.
        for (index, title) in ["Dock to Right", "Dock to Bottom", "Dock to Left", "Open in Separate Window"].enumerated() {
            let dock = item(title, #selector(BrowserWindowController.usunDockDevTools(_:)), "")
            dock.tag = index
            developer.addItem(dock)
        }
        developer.addItem(item("Toggle Dock", #selector(BrowserWindowController.usunToggleDevToolsDock(_:)), "d", [.command, .shift, .option]))
        let developerItem = NSMenuItem(title: "Developer", action: nil, keyEquivalent: "")
        developerItem.submenu = developer
        view.addItem(developerItem)

        let history = submenu(in: main, title: "History")
        history.addItem(item("Show Full History", #selector(BrowserWindowController.usunShowHistory(_:)), "y"))
        history.addItem(.separator())
        history.addItem(item("Clear History…", #selector(BrowserWindowController.usunClearHistory(_:)), ""))

        let bookmarks = submenu(in: main, title: "Bookmarks")
        bookmarks.addItem(item("Bookmark This Page", #selector(BrowserWindowController.usunToggleBookmark(_:)), "b", [.command, .shift]))
        bookmarks.addItem(.separator())
        bookmarks.addItem(item("Allow Ads on This Site", #selector(BrowserWindowController.usunToggleSiteBlocking(_:)), ""))

        let tab = submenu(in: main, title: "Tab")
        tab.addItem(item("Select Next Tab", #selector(BrowserWindowController.usunNextTab(_:)), "}"))
        tab.addItem(item("Select Previous Tab", #selector(BrowserWindowController.usunPreviousTab(_:)), "{"))
        tab.addItem(hidden(item("Select Next Tab", #selector(BrowserWindowController.usunNextTab(_:)), "\t", [.control])))
        tab.addItem(hidden(item("Select Previous Tab", #selector(BrowserWindowController.usunPreviousTab(_:)), "\t", [.control, .shift])))
        tab.addItem(.separator())
        tab.addItem(item("Move Tab to New Window", #selector(BrowserWindowController.usunMoveTabToNewWindow(_:)), ""))
        for number in 1...9 {
            let select = item("Select Tab \(number)", #selector(BrowserWindowController.usunSelectTabNumber(_:)), "\(number)")
            select.tag = number
            tab.addItem(hidden(select))
        }

        let profile = submenu(in: main, title: "Profile")
        profile.addItem(item("New Profile…", #selector(AppDelegate.usunNewProfile(_:)), "n", [.command, .option]))
        profile.addItem(item("Edit Profile…", #selector(AppDelegate.usunEditProfile(_:)), ",", [.command, .shift]))
        profile.addItem(item("Delete Profile…", #selector(AppDelegate.usunDeleteProfile(_:)), ""))
        profile.addItem(.separator())
        profile.addItem(item("Next Profile", #selector(BrowserWindowController.usunNextProfile(_:)),
                             arrowKey(NSDownArrowFunctionKey), [.command, .option]))
        profile.addItem(item("Previous Profile", #selector(BrowserWindowController.usunPreviousProfile(_:)),
                             arrowKey(NSUpArrowFunctionKey), [.command, .option]))
        for number in 1...9 {
            let select = item("Switch to Profile \(number)",
                              #selector(BrowserWindowController.usunSelectProfileNumber(_:)), "\(number)", [.command, .option])
            select.tag = number
            profile.addItem(hidden(select))
        }

        let window = submenu(in: main, title: "Window")
        window.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        // ⇧Esc, as in Chrome.
        window.addItem(item("Downloads", #selector(BrowserWindowController.usunToggleLibrary(_:)), "j", [.command, .shift]))
        window.addItem(item("Task Manager", #selector(AppDelegate.usunShowTaskManager(_:)), "\u{1b}", [.shift]))
        NSApp.windowsMenu = window

        let help = submenu(in: main, title: "Help")
        help.addItem(item("Show Crash Log", #selector(AppDelegate.usunShowCrashLog(_:)), ""))
        NSApp.helpMenu = help

        return main
    }

    private static func item(
        _ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = [.command]
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    /// The key equivalent for an arrow key (`NSLeftArrowFunctionKey` and its kin).
    private static func arrowKey(_ key: Int) -> String {
        String(Character(UnicodeScalar(key)!))
    }

    /// A shortcut that works but doesn't clutter the menu.
    private static func hidden(_ item: NSMenuItem) -> NSMenuItem {
        item.isHidden = true
        item.allowsKeyEquivalentWhenHidden = true
        return item
    }

    private static func submenu(in main: NSMenu, title: String) -> NSMenu {
        let item = NSMenuItem()
        let menu = NSMenu(title: title)
        item.submenu = menu
        main.addItem(item)
        return menu
    }
}
