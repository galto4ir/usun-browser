import AppKit
import SwiftUI
import UsunCore

/// Smoke checks of what several windows, the search field and the page's menu do
/// (new-window, search-field and page-menu: see SmokeConfig). Each returns what is wrong.
@MainActor
struct WindowsCheck {
    let session: WindowSession
    let window: NSWindow
    private var state: WindowState { session.current }

    private func until(_ done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(5)
        while !done() {
            guard Date() < end else { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return true
    }

    private func snapshot(_ name: String, of window: NSWindow) async {
        guard let dir = ProcessInfo.processInfo.environment["USUN_SNAPSHOT_DIR"] else { return }
        try? await Task.sleep(for: .seconds(0.6))
        guard let view = window.contentView, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }

    /// The browser windows other than the main one.
    private var extras: [BrowserWindowController] {
        NSApp.windows.compactMap { $0.windowController as? BrowserWindowController }
            .filter { $0.window !== window && $0.window?.isVisible == true }
    }

    /// Only the smoke window may be open at the end of a run.
    func closeExtras() async {
        for extra in extras { extra.window?.close() }
        _ = await until { extras.isEmpty }
    }

    // MARK: incognito

    /// Every address here holds this; scripts/smoke.sh then looks for it in the data folder.
    private static let marker = "usun-secret-marker"

    func incognito(url: URL) async -> String? {
        guard let app = NSApp.delegate as? AppDelegate else { return "no app" }
        func address(_ page: String, _ query: String) -> URL? { URL(string: "\(page)?\(query)", relativeTo: url)?.absoluteURL }
        guard let page = address("incognito.html", Self.marker), let login = address("login.html", "send=\(Self.marker)"),
              let file = address("usun-download.txt", Self.marker), let outside = address("smoke.html", "usun-normal-marker"),
              let origin = LoginOrigin.of(url.absoluteString) else { return "bad address \(url)" }
        let id = ProfileRecord.incognito.id
        let permissions = PermissionController.shared
        let profile = state.profile
        let made = await withCheckedContinuation { done in
            profile.setCookie(UBCookie(name: "usun_profile", value: "1"), forURL: page.absoluteString) { done.resume(returning: $0) }
        }
        guard made else { return "no cookie in the Profile" }

        /// Opens the page in a tab of `window` and gives back what it says it found.
        func visit(in window: BrowserWindowController) async -> (TabViewModel, String)? {
            guard let tab = window.session.current.newTab(url: page),
                  await until({ tab.tab?.title.hasPrefix("Usun Incognito") == true }) else { return nil }
            return (tab, tab.tab?.title ?? "")
        }

        app.usunNewIncognitoWindow(nil)
        guard let first = extras.first, first.session.isIncognito else { return "⇧⌘N opened no incognito window" }
        if let window = first.window { await snapshot("incognito", of: window) }
        guard let (tab, title) = await visit(in: first) else { return "the page didn't load" }
        guard title.hasSuffix("found: nothing") else { return "first window: \(title)" }

        // Answers are the session's own; notifications stay blocked.
        permissions.set(true, .camera, origin: origin, profileID: id)
        permissions.set(true, .notifications, origin: origin, profileID: id)
        guard permissions.decision(.camera, origin: origin, profileID: id) == true,
              permissions.decision(.notifications, origin: origin, profileID: id) == false,
              permissions.decision(.camera, origin: origin, profileID: state.profileRecord.id) == nil else {
            return "wrong permission answers"
        }

        guard let form = first.session.current.newTab(url: login),
              await until({ form.tab?.title == "LOGIN DONE" }) else { return "the login page didn't finish" }
        try? await Task.sleep(for: .seconds(1))
        guard PasswordController.shared.prompt == nil else { return "asked to save an incognito password" }

        var saved: URL?
        DownloadManager.shared.onFinished = { saved = $0 }
        tab.tab?.startDownload(ofURL: file.absoluteString)
        guard await until({ saved != nil }), let saved else { return "the download didn't finish" }
        guard getxattr(saved.path, "com.apple.metadata:kMDItemWhereFroms", nil, 0, 0, 0) < 0 else {
            return "the download says where it is from"
        }

        app.usunNewIncognitoWindow(nil)
        guard let second = extras.first(where: { $0 !== first }) else { return "no second incognito window" }
        guard let (_, shared) = await visit(in: second) else { return "the page didn't load in the second window" }
        guard shared.hasSuffix("found: COOKIE STORAGE") else { return "second window: \(shared)" }
        let cookies = await withCheckedContinuation { done in
            profile.cookies(forURL: page.absoluteString) { done.resume(returning: $0.map(\.name)) }
        }
        guard cookies == ["usun_profile"] else { return "the Profile's cookies: \(cookies)" }

        // Another app's link belongs in the Profile's window.
        let before = state.list.all.count
        app.application(NSApp, open: [outside])
        guard state.list.all.count == before + 1 else { return "a link from another app went to an incognito window" }

        tab.tab?.loadURL("chrome://crash")
        guard await until({ tab.isCrashed }) else { return "the page didn't crash" }
        guard let crash = tab.lastCrash, case .page(host: nil, _, _) = crash.kind else {
            return "the crash was logged as \(String(describing: tab.lastCrash))"
        }

        await closeExtras()
        guard extras.isEmpty else { return "the incognito windows didn't close" }
        // The closed windows are let go on the next turn, and the session with them.
        guard await until({ permissions.decision(.camera, origin: origin, profileID: id) == nil }) else {
            return "a permission was kept"
        }
        app.usunNewIncognitoWindow(nil)
        guard let last = extras.first, let (_, after) = await visit(in: last) else { return "no window after the session" }
        guard after.hasSuffix("found: nothing") else { return "after the session ended: \(after)" }
        return nil
    }

    // MARK: new-window

    func newWindow(second: URL) async -> String? {
        guard let app = NSApp.delegate as? AppDelegate, let first = state.selected else { return "no tab" }
        let store = session.profiles.store
        let profileID = state.profileRecord.id
        func saved() -> TabList {
            TabList((try? store.openTabs(profileID: profileID)) ?? [], folders: (try? store.folders(profileID: profileID)) ?? [])
        }
        // Main: a favorite (never loaded), a folder with a link, a pinned open page, and a Today tab.
        guard let favorite = state.newTab(url: second, select: false),
              let link = state.newTab(url: second, select: false),
              let today = state.newTab(url: second, select: false) else { return "no new tabs" }
        state.addToFavorites(favorite.id)
        guard let folder = state.newFolder(moving: link.id, title: "Work") else { return "no folder" }
        state.renameFolder(folder, to: "Work")
        state.togglePin(first.id)

        app.usunNewWindow(nil)
        guard let extra = extras.first else { return "⌘N opened no window" }
        let other = extra.session.current
        guard other.list.sharesSameItems(as: state.list), other.list.favorites.count == 1, other.list.folders.count == 1,
              other.list.pinned.count == 2 else { return "the new window has other links: \(other.list)" }
        guard other.list.today.count == 1, other.selected?.url == "about:blank", other.model(today.id) == nil else {
            return "the new window should show one new tab: \(other.list.today)"
        }
        if let window = extra.window { await snapshot("new-window", of: window) }

        // Changes go both ways.
        other.renameFolder(folder, to: "Projects")
        guard state.list.folder(id: folder)?.title == "Projects" else { return "a rename didn't reach the main window" }
        state.rename(favorite.id, to: "Mail")
        guard other.model(favorite.id)?.displayTitle == "Mail" else { return "a tab's name didn't reach the new window" }
        guard let added = other.newTab(url: second) else { return "no tab in the new window" }
        other.addToFavorites(added.id)
        guard state.list.favorites.map(\.id) == [favorite.id, added.id], state.model(added.id)?.isLoaded == false else {
            return "a favorite made in the new window is not in the main one"
        }
        state.saveNow()
        guard saved().favorites.count == 2, saved().today.map(\.id) == [today.id] else { return "not saved: \(saved())" }

        // Removed in the other window: the main window's open page stays, as a Today tab.
        other.closeTab(first.id)
        guard first.isLoaded, state.list.tab(id: first.id)?.section == .today, state.selectedID == first.id else {
            return "removing a link elsewhere closed the page open here"
        }

        // Without the main window the links are saved all the same, and its Today tabs kept.
        window.close()
        guard await until({ self.session.current.isShuttingDown }) else { return "the main window didn't close" }
        other.renameFolder(folder, to: "Saved")
        other.closeTab(favorite.id)  // never loaded there: it goes
        guard other.list.tab(id: favorite.id)?.section == .favorite else { return "closing removed a favorite" }
        other.archiveTab(link.id)
        let list = saved()
        guard list.folders.map(\.title) == ["Saved"], !list.contains(id: link.id), list.today.count == 2 else {
            return "changes without the main window: \(list)"
        }
        guard (try? store.archivedTabs(profileID: profileID))?.contains(where: { $0.id == link.id }) == true else {
            return "a link archived in the new window is not in the archive"
        }
        try? await Task.sleep(for: .milliseconds(200))  // the closed window is let go on the next turn
        app.usunNewWindow(nil)
        guard let main = extras.first(where: { $0.session.isSaved })?.session.current else { return "no main window came back" }
        guard main.list.sharesSameItems(as: other.list), main.list.today.count == 2 else {
            return "the main window came back with \(main.list), not \(other.list)"
        }
        return nil
    }

    // MARK: search-field

    private func field(in view: NSView?) -> CompletingFieldView? {
        guard let view, !view.isHidden else { return nil }
        if let field = view as? CompletingFieldView { return field }
        return view.subviews.lazy.compactMap { self.field(in: $0) }.first
    }

    func searchField(second: URL) async -> String? {
        let store = session.profiles.store
        let profileID = state.profileRecord.id
        for number in 1...3 {
            try? store.history.recordVisit(profileID: profileID, url: "https://github.com/usun/\(number)", title: "Repo", at: Date())
        }
        guard let tab = state.newTab(url: second, select: false),
              await until({ tab.displayTitle == "Usun Tab Two" }) else { return "tab-two.html didn't load" }
        guard let blank = state.newTab() else { return "no blank tab" }
        guard await until({ self.field(in: self.window.contentView) != nil }), let view = field(in: window.contentView) else {
            return "no search field on the start page"
        }
        window.makeFirstResponder(view.field)
        guard let editor = view.field.currentEditor() as? NSTextView else { return "the field takes no keyboard" }
        func type(_ text: String) {
            for letter in text { editor.insertText(String(letter), replacementRange: editor.selectedRange()) }
        }
        func shown() -> String {
            let text = editor.string as NSString
            let selected = editor.selectedRange()
            return "\(text.substring(to: selected.location))[\(text.substring(with: selected))]"
        }
        type("git")
        guard shown() == "git[hub.com]" else { return "“git” shows \(shown())" }
        await snapshot("search-field", of: window)
        type("h")
        guard shown() == "gith[ub.com]" else { return "typing on shows \(shown())" }
        editor.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        guard shown() == "gith[]" else { return "Delete shows \(shown())" }
        editor.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        guard shown() == "git[]" else { return "a second Delete shows \(shown())" }
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        guard shown() == "[]" else { return "Esc leaves \(shown())" }
        // Pasted text is not completed.
        editor.insertText("git", replacementRange: editor.selectedRange())
        guard shown() == "git[]" else { return "pasting shows \(shown())" }
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        // An open tab by its name; Return goes there, and the blank tab goes away.
        type("usun tab")
        guard shown() == "usun tab[ Two]" else { return "“usun tab” shows \(shown())" }
        editor.doCommand(by: #selector(NSResponder.insertTab(_:)))
        guard shown() == "usun tab Two[]" else { return "Tab shows \(shown())" }
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        guard await until({ self.state.selectedID == tab.id && self.state.model(blank.id) == nil }) else {
            return "Return didn't switch to the tab"
        }
        // The command bar has the same field.
        guard let controller = window.windowController as? BrowserWindowController else { return "no controller" }
        controller.showCommandBar(.newTab)
        guard let bar = controller.commandBar else { return "no command bar" }
        bar.model.type("git", completes: true)
        guard bar.model.completion == SearchCompletion(suffix: "hub.com", hint: "— Open") else {
            return "the command bar completes “git” with \(bar.model.completion)"
        }
        bar.close()
        return nil
    }

    // MARK: download-list

    func downloadList() async -> String? {
        guard ProcessInfo.processInfo.environment["USUN_DOWNLOADS_DIR"]?.isEmpty == false else {
            return "needs USUN_DOWNLOADS_DIR: never the user's own Downloads"
        }
        let manager = DownloadManager.shared
        let file = manager.folder.appendingPathComponent("A rather long name for a downloaded picture.txt")
        do {
            try FileManager.default.createDirectory(at: manager.folder, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: file)
        } catch { return "can't write the test file: \(error)" }
        let board = NSPasteboard(name: .init("usun-smoke-\(ProcessInfo.processInfo.processIdentifier)"))
        defer { board.releaseGlobally() }
        var revealed: [String] = [], trashed: [String] = []
        manager.pasteboard = board
        manager.reveal = { revealed.append($0.lastPathComponent) }
        manager.recycle = { url, done in
            trashed.append(url.lastPathComponent)
            try? FileManager.default.removeItem(at: url)
            done()
        }
        manager.ensureWatching()
        manager.reload()
        guard await until({ manager.files.count == 1 }) else { return "\(manager.files.count) files listed" }

        // The list by itself in a window, at the sidebar's usual width.
        final class Host: NSHostingView<AnyView> {
            override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        }
        let size = NSSize(width: 300, height: 110)
        let host = Host(rootView: AnyView(VStack { Spacer(minLength: 0); RecentDownloadsPeek(onOpenLibrary: {}) }
            .frame(width: size.width, height: size.height).environment(\.peekShowsButtons, true)))
        let list = NSWindow(contentRect: NSRect(origin: window.frame.origin, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        list.isReleasedWhenClosed = false
        list.contentView = host
        list.orderFront(nil)
        defer { list.close() }
        try? await Task.sleep(for: .milliseconds(300))
        await snapshot("download-list", of: list)
        // Buttons of 24, 2 apart, 12 from the edge; the row's middle is 28 above the foot.
        func click(_ indexFromEnd: Int) {
            let point = NSPoint(x: size.width - 12 - 12 - CGFloat(indexFromEnd) * 26, y: 28)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: list.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    list.sendEvent(event)
                }
            }
        }
        click(2)
        guard await until({ (board.readObjects(forClasses: [NSURL.self]) as? [URL])?.first?.lastPathComponent == file.lastPathComponent })
        else { return "Copy didn't copy the file" }
        click(1)
        guard await until({ revealed == [file.lastPathComponent] }) else { return "Show in Finder showed \(revealed)" }
        click(0)
        guard await until({ trashed == [file.lastPathComponent] && manager.files.isEmpty }) else { return "Move to Trash took \(trashed)" }
        return nil
    }

    // MARK: external-link

    func externalLink() async -> String? {
        guard let model = state.selected, let tab = model.tab else { return "no tab" }
        let page = model.url
        var opened: [String] = []
        ExternalLinks.shared.open = { opened.append($0.absoluteString) }
        func texts(_ view: NSView?) -> [String] {
            guard let view else { return [] }
            return ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap { texts($0) }
        }
        func answer(_ response: NSApplication.ModalResponse) async -> String? {
            guard await until({ window.attachedSheet != nil }), let sheet = window.attachedSheet else { return "no question" }
            let shown = texts(sheet.contentView)
            guard shown.contains("Open App Store?") else { return "the question says \(shown)" }
            window.endSheet(sheet, returnCode: response)
            sheet.orderOut(nil)
            return await until({ window.attachedSheet == nil }) ? nil : "the question stayed"
        }
        if let problem = await answer(.alertSecondButtonReturn) { return "by itself: \(problem)" }
        try? await Task.sleep(for: .seconds(2.5))
        guard window.attachedSheet == nil else { return "asked twice without a click" }
        guard model.url == page, tab.title == "Usun External", state.list.all.count == 1, opened.isEmpty else {
            return "Cancel left \(model.url) “\(tab.title)”, opened \(opened)"
        }
        for (y, id) in [(40.0, "id1"), (120.0, "id2")] {
            tab.clickPage(at: NSPoint(x: 40, y: y))
            if let problem = await answer(.alertFirstButtonReturn) { return "link \(id): \(problem)" }
            guard opened.last == "macappstore://apps.apple.com/app/\(id)" else { return "link \(id) opened \(opened)" }
        }
        guard model.url == page, state.list.all.count == 1 else { return "a link left the page or made a tab" }

        // "Always allow": the box, then no question for that site, on that link type only.
        let link = "macappstore://apps.apple.com/app/id3", profileID = state.profileRecord.id
        func request(_ site: String, _ link: String) {
            ExternalLinks.shared.handle(link, userGesture: true, requester: site, profileID: profileID, window: window)
        }
        func box(_ view: NSView?) -> NSButton? {
            guard let view else { return nil }
            if let button = view as? NSButton, button.title.hasPrefix("Always allow") { return button }
            return view.subviews.lazy.compactMap { box($0) }.first
        }
        request("http://a.example/x", link)
        guard box(window.attachedSheet?.contentView) == nil else { return "an http site can be remembered" }
        if let problem = await answer(.alertSecondButtonReturn) { return "http: \(problem)" }
        request("https://a.example/x", link)
        guard let always = box(window.attachedSheet?.contentView) else { return "no Always allow box" }
        if let sheet = window.attachedSheet { await snapshot("external-link", of: sheet) }
        always.state = .on
        if let problem = await answer(.alertFirstButtonReturn) { return "always: \(problem)" }
        let before = opened.count
        request("https://a.example/y", link)
        guard opened.count == before + 1, window.attachedSheet == nil else { return "asked although always allowed" }
        request("https://b.example/", link)
        if let problem = await answer(.alertSecondButtonReturn) { return "another site: \(problem)" }
        PermissionController.shared.setMayOpenApp(false, scheme: "macappstore", origin: "https://a.example", profileID: profileID)
        request("https://a.example/y", link)
        if let problem = await answer(.alertSecondButtonReturn) { return "after taking it back: \(problem)" }

        // Typed or a bookmark: asks, and no empty tab stays.
        guard state.newTab(url: URL(string: link)!) == nil else { return "an app link made a tab" }
        if let problem = await answer(.alertFirstButtonReturn) { return "new tab: \(problem)" }
        model.open(link)
        if let problem = await answer(.alertFirstButtonReturn) { return "typed: \(problem)" }
        guard opened.count == before + 3, model.url == page, state.list.all.count == 1 else { return "typed links opened \(opened)" }
        return nil
    }

    // MARK: page-menu

    func pageMenu() async -> String? {
        guard let model = state.selected, let tab = model.tab else { return "no tab" }
        func menu(_ x: Double, _ y: Double) async -> [String] {
            var titles: [String]?
            tab.readMenu(at: NSPoint(x: x, y: y)) { titles = $0 }
            _ = await until { titles != nil }
            return titles ?? []
        }
        let inspect = ["-", "Inspect"]
        let link = await menu(40, 40)
        let onLink = ["Open Link in New Tab", "Open Link in New Window", "Open Link in Split View", "Download Linked File", "Copy Link Address"]
        // macOS selects the word under a right-click.
        let searches = link.contains(where: { $0.hasPrefix("Search Google for “Second") })
        guard link.starts(with: onLink), link.last == "Inspect", link.count == onLink.count + 2 || searches else {
            return "on a link: \(link)"
        }
        let image = await menu(60, 140)
        guard image == ["Save Image to Downloads", "Copy Image", "Copy Image Address"] + inspect else { return "on an image: \(image)" }
        let text = await menu(40, 255)
        guard text.contains("Copy"), text.contains("Search Google for “Terra”"), text.last == "Inspect" else { return "on text: \(text)" }
        let page = await menu(400, 400)
        guard page.starts(with: ["Back", "Forward", "Reload"]), page.contains("View Page Source"), page.last == "Inspect" else {
            return "on the page: \(page)"
        }
        NSLog("Usun smoke: menus %@ | %@ | %@", "\(link)", "\(text)", "\(page)")

        // The link's items do what they say.
        guard let second = URL(string: "tab-two.html", relativeTo: URL(string: model.url))?.absoluteURL else { return "no URL" }
        model.onWantsNewWindow?(model, second)
        guard let extra = extras.first else { return "Open Link in New Window opened none" }
        guard extra.session.current.list.all.map(\.url) == [second.absoluteString] else {
            return "the new window shows \(extra.session.current.list.all.map(\.url))"
        }
        guard model.canSplit?() == true else { return "no room for a split" }
        model.onWantsSplit?(model, second)
        guard state.list.split(containing: model.id)?.layout.paneCount == 2 else { return "Open Link in Split View made no split" }
        return nil
    }
}
