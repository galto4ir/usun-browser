import AppKit
import UsunCore

/// The `find` smoke run: ⌘F in find.html (three matches, the last far below).
@MainActor
struct FindCheck {
    let session: WindowSession
    let window: NSWindow
    private var state: WindowState { session.current }

    private func until(_ done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(5)
        while !done() {
            guard Date() < end else { return false }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return true
    }

    private func bar(in view: NSView?) -> FindBarView? {
        guard let view, !view.isHidden else { return nil }
        if let bar = view as? FindBarView { return bar }
        return view.subviews.lazy.compactMap { bar(in: $0) }.first
    }

    /// Runs the menu item with that shortcut, if it is enabled.
    private func press(_ key: String, _ flags: NSEvent.ModifierFlags = .command) -> Bool {
        func item(in menu: NSMenu?) -> NSMenuItem? {
            for item in menu?.items ?? [] {
                if item.keyEquivalent == key, item.keyEquivalentModifierMask == flags { return item }
                if let found = submenuItem(item.submenu) { return found }
            }
            return nil
        }
        func submenuItem(_ menu: NSMenu?) -> NSMenuItem? {
            menu?.items.first { $0.keyEquivalent == key && $0.keyEquivalentModifierMask == flags }
        }
        guard let found = item(in: NSApp.mainMenu), let action = found.action,
              let controller = window.windowController as? BrowserWindowController, controller.validateMenuItem(found) else { return false }
        return NSApp.sendAction(action, to: controller, from: found)
    }

    func run(second: URL) async -> String? {
        let page = second.deletingLastPathComponent().appendingPathComponent("find.html")
        let first = state.selectedID
        guard let tab = state.newTab(url: page), await until({ tab.tab?.title == "Usun Find" && !tab.isLoading }) else {
            return "find.html didn't load"
        }
        guard bar(in: window.contentView) == nil else { return "the find bar shows before ⌘F" }
        guard press("f"), let bar = bar(in: window.contentView) else { return "⌘F shows no find bar" }
        guard let editor = bar.field.currentEditor() as? NSTextView else { return "the find bar has no keyboard" }
        func status(_ text: String) async -> Bool { await until { bar.status.stringValue == text } }

        for letter in "needle" { editor.insertText(String(letter), replacementRange: editor.selectedRange()) }
        guard await status("1 of 3") else { return "“needle” shows “\(bar.status.stringValue)”" }
        await snapshot()
        let shown = bar.convert(bar.field.bounds, from: bar.field)
        guard shown.width > 120, abs(shown.midY - bar.bounds.midY) < 3 else { return "the text field is squeezed: \(shown)" }
        guard bar.field.currentEditor() === editor else { return "searching took the keyboard from the bar" }
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        guard await status("2 of 3") else { return "Return shows “\(bar.status.stringValue)”" }
        guard press("g"), await status("3 of 3") else { return "⌘G shows “\(bar.status.stringValue)”" }
        guard await until({ tab.tab?.title == "Usun Find Below" }) else { return "the page didn't scroll to the match" }
        bar.next.performClick(nil)
        guard await status("1 of 3") else { return "it didn't wrap around: “\(bar.status.stringValue)”" }
        guard await until({ tab.tab?.title == "Usun Find" }) else { return "the page didn't scroll back up" }
        guard press("g", [.command, .shift]), await status("3 of 3") else { return "⇧⌘G shows “\(bar.status.stringValue)”" }

        editor.insertText("xyz", replacementRange: editor.selectedRange())
        guard await status("No results"), !bar.next.isEnabled else { return "no match shows “\(bar.status.stringValue)”" }
        // In a box that scrolls inside the page, back at the top; zoomed in, which moves everything.
        for _ in 1...3 { tab.tab?.zoom(.zoomIn) }
        editor.selectAll(nil)
        editor.insertText("thimble", replacementRange: editor.selectedRange())
        guard await status("1 of 1"), await until({ tab.tab?.title == "Usun Find Inside" }) else {
            return "the box didn't scroll to its match: “\(bar.status.stringValue)”, \(tab.tab?.title ?? "")"
        }
        tab.tab?.zoom(.resetZoom)
        editor.selectAll(nil)
        editor.insertText("needle", replacementRange: editor.selectedRange())
        guard await until({ bar.status.stringValue.hasSuffix("of 3") }) else { return "typing again found nothing" }

        // Esc closes it; ⌘F brings the last search back.
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        guard bar.isHidden, !tab.find.isOpen else { return "Esc left the bar" }
        guard press("f"), !bar.isHidden, bar.field.stringValue == "needle",
              await until({ bar.status.stringValue.hasSuffix("of 3") }) else { return "the last search didn't come back" }

        // Another tab has none; coming back it is still there.
        guard let other = state.newTab(url: second), await until({ other.tab?.title == "Usun Tab Two" }) else { return "tab-two.html didn't load" }
        guard self.bar(in: window.contentView) == nil else { return "another tab shows the bar" }
        state.select(tab.id)
        guard self.bar(in: window.contentView)?.field.stringValue == "needle" else { return "the bar went with a tab switch" }

        // Another page closes it.
        tab.open(second.absoluteString)
        guard await until({ !tab.find.isOpen }), self.bar(in: window.contentView) == nil else { return "the bar stayed on a new page" }

        guard state.newTab() != nil else { return "no blank tab" }
        guard !press("f") else { return "⌘F works on a blank tab" }
        guard let first else { return "no first tab" }
        state.select(first)
        return nil
    }

    /// For development: a picture of the bar.
    private func snapshot() async {
        guard let dir = ProcessInfo.processInfo.environment["USUN_SNAPSHOT_DIR"], let view = window.contentView,
              let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/find.png"))
    }
}
