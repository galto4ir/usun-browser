import AppKit
import SwiftUI
import UniformTypeIdentifiers
import UsunCore

/// The `tab-to-window` smoke run: tabs dragged out of the window, moved from the menu, and
/// dropped on a page's edges. The mouse is played (TabDragTracker's stand-ins, DragInfo).
@MainActor
struct TabToWindowCheck {
    let session: WindowSession
    let window: NSWindow
    private var state: WindowState { session.current }
    private var tracker: TabDragTracker { .shared }

    private var extras: [BrowserWindowController] {
        NSApp.windows.compactMap { $0.windowController as? BrowserWindowController }
            .filter { $0.window !== window && $0.window?.isVisible == true }
    }

    private func until(_ done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(5)
        while !done() {
            guard Date() < end else { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return true
    }

    func run(page smoke: URL) async -> String? {
        let page = smoke.deletingLastPathComponent().appendingPathComponent("move.html")
        if let problem = dragType() { return problem }
        if let problem = await splits() { return problem }
        return await moves(page: page)
    }

    /// A row drags as Usun's own type and not as text, which other apps would take. (Not
    /// with a real drag: macOS holds the app in it until the mouse button is really released.)
    private func dragType() -> String? {
        let types = SidebarDragItem.tab("id").itemProvider.registeredTypeIdentifiers
        guard types == [SidebarDragItem.type.identifier], UTType(SidebarDragItem.type.identifier) != nil else {
            return "a tab drags as \(types)"
        }
        return nil
    }

    private func overlay(in view: NSView?) -> DropOverlayView? {
        guard let view else { return nil }
        if let found = view as? DropOverlayView { return found }
        return view.subviews.lazy.compactMap { overlay(in: $0) }.first
    }

    private func splits() async -> String? {
        guard let shown = state.selected, let other = state.newTab(select: false),
              let overlay = overlay(in: window.contentView) else { return "no tabs to split" }
        tracker.isButtonDown = { true }
        var paneMoves = 0
        let places: [(String, CGFloat, CGFloat, SplitEdge)] = [
            ("left", 0.05, 0.5, .left), ("right", 0.95, 0.5, .right), ("top", 0.5, 0.05, .top), ("bottom", 0.5, 0.95, .bottom),
        ]
        for (name, x, y, edge) in places {
            state.select(shown.id)
            window.contentView?.layoutSubtreeIfNeeded()
            tracker.began(.tab(other.id), state: state, ontoPanes: true)
            guard !overlay.isHidden else { return "\(name): the page takes no drops" }
            let info = DragInfo(SidebarDragItem.tab(other.id).payload, in: window)
            info.draggingLocation = overlay.convert(NSPoint(x: overlay.bounds.width * x, y: overlay.bounds.height * y), to: nil)
            let answer = overlay.draggingEntered(info)
            guard !answer.isEmpty, info.draggingSourceOperationMask.contains(answer) else {
                return "\(name): the page answers \(answer.rawValue), which macOS refuses"
            }
            guard overlay.performDragOperation(info) else { return "\(name): the drop failed" }
            let wanted = SplitLayout.pane(shown.id).inserting(other.id, beside: shown.id, edge: edge)
            guard let split = state.list.split(containing: shown.id), split.layout == wanted else {
                return "\(name): wrong split \(String(describing: state.list.split(containing: shown.id)?.layout))"
            }
            // Then from there to every other side, dropped on the other pane and on its own.
            for (side, x, y, to) in places + places.reversed() {
                for own in [false, true] {
                    window.contentView?.layoutSubtreeIfNeeded()
                    guard let layout = state.list.split(containing: other.id)?.layout,
                          let wanted = layout.moving(other.id, beside: own ? other.id : shown.id, edge: to) else { continue }
                    guard let pane = overlay.frames()?.panes.first(where: { $0.tabID == (own ? other.id : shown.id) })?.rect else {
                        return "\(name) to \(side): no pane"
                    }
                    tracker.began(.tab(other.id), state: state, ontoPanes: true)
                    info.draggingLocation = overlay.convert(
                        NSPoint(x: pane.minX + pane.width * x, y: pane.minY + pane.height * y), to: nil)
                    guard overlay.draggingUpdated(info) == .copy, overlay.performDragOperation(info) else {
                        return "\(name) to \(side): the pane can't be moved"
                    }
                    guard state.list.split(containing: other.id)?.layout == wanted, state.selectedID == other.id else {
                        return "\(name) to \(side): moved to the wrong place"
                    }
                    paneMoves += 1
                    // The panes follow on the next turn.
                    try? await Task.sleep(for: .milliseconds(60))
                }
            }
            state.separateTabs(split.id)
        }
        NSLog("Usun smoke: panes moved %d times", paneMoves)
        // The header's buttons.
        state.dropTab(other.id, beside: shown.id, edge: .right)
        guard let split = state.list.split(containing: shown.id) else { return "no split to arrange" }
        await snapshot("split-card")
        state.arrangeSplit(split.id, .stacked)
        guard state.list.split(id: split.id)?.layout.arrangement == .stacked else { return "the split didn't stack" }
        state.arrangeSplit(split.id, .sideBySide)
        guard state.list.split(id: split.id)?.layout.arrangement == .sideBySide else { return "the split isn't side by side" }
        state.closeTab(other.id)
        guard await until({ state.list.split(id: split.id) == nil && state.model(other.id) == nil }), shown.isLoaded else {
            return "closing one pane didn't leave the other"
        }
        guard paneMoves >= 24 else { return "only \(paneMoves) pane moves were possible" }
        return nil
    }

    /// For development: the sidebar, and a split's card as it looks under the pointer.
    private func snapshot(_ name: String) async {
        guard let dir = ProcessInfo.processInfo.environment["USUN_SNAPSHOT_DIR"], let view = window.contentView else { return }
        try? await Task.sleep(for: .seconds(0.8))
        if let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: image)
            try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        let cards = VStack(spacing: 12) {
            ForEach([2, 3, 4], id: \.self) { count in
                let layout = SplitLayout.row((0..<count).map(String.init))!.arranged(count == 2 ? .stacked : .grid)!
                SplitCard(layout: layout, isSelected: true, hovering: true, header: AnyView(SplitHeader(
                    layout: layout, hovering: true, actions: .init(onArrange: { _ in }, onSeparate: {}, onClose: {})
                ))) { index in
                    SplitCellLabel(icon: nil, title: ["Facebook", "Google", "Messenger", "Calendar"][index], isFocused: index == 1,
                                   showsFocus: true, hovering: index == 0, onClose: {})
                }
            }
        }
        .frame(width: 280).padding(16).background(Color(white: 0.16))
        let renderer = ImageRenderer(content: cards)
        renderer.scale = 2
        if let image = renderer.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)) {
            try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name)-hover.png"))
        }
    }

    /// Lets tab `id` go at `point`, with a key pressed on the way or not.
    private func drag(_ id: String, to point: NSPoint, key: Bool = false) async {
        var isDown = true
        var keys: UInt32 = 0
        tracker.isButtonDown = { isDown }
        tracker.keyPresses = { keys }
        tracker.pointer = { point }
        tracker.began(.tab(id), state: state, ontoPanes: true)
        if key { keys += 1 }
        try? await Task.sleep(for: .milliseconds(150))
        isDown = false
        try? await Task.sleep(for: .milliseconds(600))
    }

    private func moves(page: URL) async -> String? {
        guard let app = NSApp.delegate as? AppDelegate, let first = state.selected,
              let tab = state.newTab(url: page),
              await until({ tab.tab?.title.hasPrefix("Usun Move 0") == true }), let browser = tab.tab else { return "move.html didn't load" }
        let title = browser.title
        let outside = NSPoint(x: window.frame.minX - 5000, y: window.frame.midY)

        await drag(tab.id, to: NSPoint(x: window.frame.midX, y: window.frame.midY))
        guard extras.isEmpty else { return "a drop on the window opened another" }
        await drag(tab.id, to: outside, key: true)
        guard extras.isEmpty, state.model(tab.id) === tab else { return "a cancelled drag moved the tab" }

        await drag(tab.id, to: outside)
        guard extras.count == 1, let extra = extras.first else { return "the drop opened \(extras.count) windows" }
        let other = extra.session.current
        guard other.list.today.map(\.id) == [tab.id], other.selectedID == tab.id, other.profileRecord.id == state.profileRecord.id else {
            return "the new window shows \(other.list.today)"
        }
        guard !state.list.contains(id: tab.id), state.model(tab.id) == nil, state.selectedID == first.id else {
            return "the old window kept the tab"
        }
        try? await Task.sleep(for: .milliseconds(500))
        guard tab.tab === browser, !browser.isClosed, browser.title == title else { return "the page loaded again" }
        guard browser.view.window === extra.window, first.tab?.view.window === window else { return "a page is in the wrong window" }
        guard !other.canMoveToNewWindow(tab.id) else { return "a window's only tab could move again" }

        // The moved tab works in its new window: its title and closing reach that window.
        other.rename(tab.id, to: "Moved")
        guard other.list.tab(id: tab.id)?.customTitle == "Moved" else { return "a change didn't reach the new window" }

        // A pinned tab stays in both, its page moves.
        guard let pinned = state.newTab(url: page), await until({ pinned.tab?.title.hasPrefix("Usun Move 0") == true }) else {
            return "the second page didn't load"
        }
        state.togglePin(pinned.id)
        guard let second = app.moveToNewWindow(pinned.id, from: state) else { return "the pinned tab didn't move" }
        guard second.session.current.model(pinned.id) === pinned, second.session.current.list.today.isEmpty,
              pinned.tab?.view.window === second.window,
              let copy = state.model(pinned.id), copy !== pinned, !copy.isLoaded, state.list.tab(id: pinned.id)?.section == .pinned else {
            return "the pinned tab isn't in both windows"
        }

        // The shown tab dropped on its own page, near an edge too: a new window, no split.
        guard let own = state.newTab(url: page), await until({ own.tab?.title.hasPrefix("Usun Move 0") == true }),
              let overlay = overlay(in: window.contentView) else { return "the third page didn't load" }
        window.contentView?.layoutSubtreeIfNeeded()
        let windows = extras.count
        tracker.isButtonDown = { true }
        tracker.began(.tab(own.id), state: state, ontoPanes: true)
        let info = DragInfo(SidebarDragItem.tab(own.id).payload, in: window)
        for x in [0.5, 0.05] {
            info.draggingLocation = overlay.convert(NSPoint(x: overlay.bounds.width * x, y: overlay.bounds.midY), to: nil)
            guard overlay.draggingUpdated(info) == .copy else { return "a tab's own page takes no drop at \(x)" }
        }
        guard overlay.performDragOperation(info), await until({ extras.count == windows + 1 }) else {
            return "a tab dropped on its own page opened no window"
        }
        guard !state.list.contains(id: own.id), own.tab?.view.window != nil, own.tab?.view.window !== window else {
            return "the tab dropped on its own page didn't move"
        }

        // Quitting.
        app.returnMovedTabs()
        state.saveNow()
        let saved = (try? session.profiles.store.openTabs(profileID: state.profileRecord.id)) ?? []
        guard saved.contains(where: { $0.id == tab.id && $0.section == .today }) else { return "quitting would lose the moved tab" }
        return nil
    }
}
