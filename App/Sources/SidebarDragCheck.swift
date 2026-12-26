import AppKit
import UsunCore

/// The `sidebar-drag` smoke run: drags tabs and folders over the real sidebar. AppKit's
/// part (NSDraggingInfo) is played here, so no mouse is moved; SwiftUI's drop handling,
/// the marker and the WindowState are the real ones. Each drop must do exactly what the
/// marker promised, and no marker may be left behind however a drag ends.
@MainActor
final class SidebarDragCheck {
    private let state: WindowState
    private let window: NSWindow
    private var tracker: TabDragTracker { .shared }
    private var isButtonDown = false
    /// The same places on every run.
    private var seed: UInt64 = 20261222

    init(state: WindowState, window: NSWindow) {
        self.state = state
        self.window = window
    }

    /// Runs every check; nil, or what went wrong.
    func run() async -> String? {
        tracker.isButtonDown = { [weak self] in self?.isButtonDown ?? false }
        // Inside the window, wherever the real mouse is: outside, a tab gets its own window.
        let middle = NSPoint(x: window.frame.midX, y: window.frame.midY)
        tracker.pointer = { middle }
        for index in 0..<8 {
            guard let tab = state.newTab(select: false) else { return "could not make a tab" }
            state.rename(tab.id, to: "Tab \(index)")
        }
        guard let a = state.newFolder(title: "A"), let b = state.newFolder(title: "B"),
              let c = state.newFolder(title: "C") else { return "could not make the folders" }
        state.renamingFolderID = nil
        let ids = state.list.today.map(\.id)
        state.moveTab(ids[1], toFolder: a)
        state.moveTab(ids[2], toFolder: b)
        state.togglePin(ids[3])
        state.addToFavorites(ids[4])
        await settle()
        guard destination(at: 200) != nil else { return "the sidebar takes no drags" }

        if let problem = await folderClicks(c, below: b) { return problem }
        if let problem = await leftBehind(ids[5]) { return problem }
        if let problem = await closedFolderOpens(ids[5], folder: c) { return problem }
        if let problem = await randomDrops(count: 120) { return problem }
        return nil
    }

    // MARK: Checks

    /// A click opens or closes a folder at once (it must not wait to see whether a second
    /// click follows); a double-click renames it and leaves it as it was.
    private func folderClicks(_ folder: String, below: String) async -> String? {
        await settle(0.6)  // the rows just made slide in
        begin(.tab(state.list.today[0].id))
        let y = await find { if case .row(.folder(folder), _) = $0 { return true } else { return false } }
        let lower = await find { if case .row(.folder(below), _) = $0 { return true } else { return false } }
        isButtonDown = false
        tracker.ended()
        guard let y, let lower else { return "the folders' rows were not found" }
        var waits: [Int] = []
        for _ in 0..<4 {
            let wasOpen = state.list.folder(id: folder)?.isOpen
            let start = Date()
            click(at: y + 10, count: 1)
            while state.list.folder(id: folder)?.isOpen == wasOpen, Date().timeIntervalSince(start) < 2 { await settle(0.002) }
            waits.append(Int(Date().timeIntervalSince(start) * 1000))
            await settle(0.7)  // past the double-click time
        }
        NSLog("Usun smoke: a folder opened or closed %@ ms after the click", waits.map(String.init).joined(separator: ", "))
        guard waits.allSatisfy({ $0 < 100 }) else { return "a folder waits \(waits) ms after a click" }
        // Two folders, the second while the first one's rows still move.
        let before = state.list.folders.map(\.isOpen)
        click(at: lower + 10, count: 1)
        await settle(0.05)
        click(at: y + 10, count: 1)
        await settle(0.3)
        let toggled = zip(state.list.folders, before).filter { $0.isOpen != $1 }.map(\.0.id)
        guard Set(toggled) == [folder, below] else { return "two quick clicks toggled \(toggled.count) of 2 folders" }
        await settle(0.5)
        let wasOpen = state.list.folder(id: folder)?.isOpen
        click(at: y + 10, count: 1)
        await settle(0.08)
        click(at: y + 10, count: 2)
        await settle(0.6)
        guard state.renamingFolderID == folder else { return "a double-click did not rename the folder" }
        state.renamingFolderID = nil
        await settle()
        return state.list.folder(id: folder)?.isOpen == wasOpen ? nil : "a double-click left the folder toggled"
    }

    private func click(at y: CGFloat, count: Int) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point(y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: type == .leftMouseDown ? 1 : 0)
            else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }

    /// However a drag ends, its marker goes: SwiftUI is told of no exit here, as happens
    /// when the button comes up elsewhere or the row under the pointer changes.
    private func leftBehind(_ id: String) async -> String? {
        begin(.tab(id))
        guard let y = await findMarker() else { return "a drag over the sidebar shows no marker" }
        isButtonDown = false
        await settle(0.6)
        if let left = state.dropMarker.target { return "the marker stayed after the drag ended: \(left)" }
        // One more report after the end.
        _ = move(to: y, tracker.item)
        if let left = state.dropMarker.target { return "a late report brought the marker back: \(left)" }

        // Text dragged from a page is no tab.
        isButtonDown = true
        let info = DragInfo("just some text", in: window)
        for y in stride(from: 60, to: bottom, by: 12) {
            info.draggingLocation = point(y)
            _ = destination(at: y)?.draggingUpdated(info)
            if let left = state.dropMarker.target { return "dragged text shows a marker: \(left)" }
        }
        isButtonDown = false
        return nil
    }

    /// Resting on a closed folder opens it; dropped, the tab is inside.
    private func closedFolderOpens(_ id: String, folder: String) async -> String? {
        if state.list.folder(id: folder)?.isOpen == true { state.toggleFolder(folder) }
        await settle()
        begin(.tab(id))
        defer { isButtonDown = false }
        guard let y = await find({ $0 == .row(.folder(folder), .into) }) else { return "a folder takes no drop" }
        await settle(FolderSpringLoader.delay + 0.3)
        guard state.list.folder(id: folder)?.isOpen == true else { return "resting on a closed folder did not open it" }
        await perform(at: y, .tab(id))
        return state.list.tab(id: id)?.folderID == folder ? nil : "the tab is not in the folder it was dropped on"
    }

    private func randomDrops(count: Int) async -> String? {
        var changed = 0
        var places: Set<String> = []
        for step in 0..<count {
            let items = state.list.all.map { TabListItem.tab($0.id) } + state.list.folders.map { .folder($0.id) }
            let item = items[random(items.count)]
            if step % 15 == 14, let folder = state.list.folders.first { state.toggleFolder(folder.id); await settle() }
            begin(item)
            let y = CGFloat(56 + random(Int(bottom) - 56))
            // On the way there, over everything between.
            for step in 1...4 { _ = move(to: 56 + (y - 56) * CGFloat(step) / 4, item) }
            guard let place = tracker.place else { isButtonDown = false; tracker.ended(); continue }
            var expected = state.list
            let before = state.list
            let allowed = expected.drop(item, at: place)
            let marker = state.dropMarker.target
            guard marker == (allowed && expected != before ? place : nil) else {
                return "step \(step): over \(place) with \(item) the marker is \(String(describing: marker))"
            }
            if step % 10 == 9 {
                // Let go elsewhere: nothing moves.
                isButtonDown = false
                await settle(0.5)
                guard state.list == before else { return "step \(step): a cancelled drag moved something" }
            } else {
                await perform(at: y, item)
                guard Self.places(state.list) == Self.places(expected) else {
                    return "step \(step): \(item) at \(place) gave \(Self.places(state.list)), not \(Self.places(expected))"
                }
                if expected != before { changed += 1 }
                switch place {
                case .row(.tab, let zone): places.insert("tab \(zone)")
                case .row(.folder, let zone): places.insert("folder \(zone)")
                default: places.insert("\(place)".components(separatedBy: "(")[0])
                }
            }
            if let left = state.dropMarker.target { return "step \(step): the marker stayed: \(left)" }
        }
        NSLog("Usun smoke: sidebar-drag moved %d times, onto: %@", changed, places.sorted().joined(separator: ", "))
        return changed > count / 4 ? nil : "only \(changed) of \(count) drops moved anything"
    }

    // MARK: Playing a drag

    private func begin(_ item: TabListItem) {
        isButtonDown = true
        tracker.began(item, state: state, ontoPanes: false)
    }

    private func move(to y: CGFloat, _ item: TabListItem?) -> NSDragOperation {
        let info = DragInfo(payload(item), in: window)
        info.draggingLocation = point(y)
        let view = destination(at: y)
        if view !== current {
            current?.draggingExited(info)
            current = view
            _ = view?.draggingEntered(info)
        }
        operation = view?.draggingUpdated(info) ?? []
        return operation
    }

    /// What the view under the pointer last answered.
    private var operation: NSDragOperation = []
    private weak var current: NSView?

    /// Lets go at `y`, as AppKit does: the drop is only made where it was accepted.
    private func perform(at y: CGFloat, _ item: TabListItem) async {
        let accepted = operation != []
        let info = DragInfo(payload(item), in: window)
        info.draggingLocation = point(y)
        isButtonDown = false
        if accepted, let current, current.prepareForDragOperation(info), current.performDragOperation(info) {
            current.concludeDragOperation(info)
        } else {
            current?.draggingExited(info)
        }
        current = nil
        await settle()
        tracker.ended()
    }

    private func findMarker() async -> CGFloat? {
        for y in stride(from: 56, to: bottom, by: 5) {
            _ = move(to: y, tracker.item)
            if state.dropMarker.target != nil { return y }
        }
        return nil
    }

    private func find(_ isIt: (SidebarDropTarget) -> Bool) async -> CGFloat? {
        for y in stride(from: 56, to: bottom, by: 4) {
            _ = move(to: y, tracker.item)
            if let place = tracker.place, isIt(place) { return y }
        }
        return nil
    }

    private func payload(_ item: TabListItem?) -> String {
        switch item {
        case .tab(let id)?: return SidebarDragItem.tab(id).payload
        case .folder(let id)?: return SidebarDragItem.folder(id).payload
        case nil: return ""
        }
    }

    // MARK: Places

    private var height: CGFloat { window.contentView?.bounds.height ?? 0 }
    private var bottom: CGFloat { height - 60 }

    /// `y` points below the window's top, in the middle of the sidebar.
    private func point(_ y: CGFloat) -> NSPoint { NSPoint(x: 120, y: height - y) }

    /// The deepest view under the point that takes text, as AppKit picks it.
    private func destination(at y: CGFloat) -> NSView? {
        guard let content = window.contentView else { return nil }
        func search(_ view: NSView) -> NSView? {
            guard !view.isHidden, view.bounds.contains(view.convert(point(y), from: nil)) else { return nil }
            for child in view.subviews.reversed() { if let found = search(child) { return found } }
            return view.registeredDraggedTypes.isEmpty ? nil : view
        }
        return search(content)
    }

    private static func places(_ list: TabList) -> [String] {
        list.all.map { "\($0.id.prefix(4)) \($0.section) \($0.folderID?.prefix(4) ?? "-") \($0.position)" }
            + list.folders.map { "F\($0.id.prefix(4)) \($0.position) \($0.isOpen)" }
    }

    private func random(_ limit: Int) -> Int {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((seed >> 33) % UInt64(max(limit, 1)))
    }

    private func settle(_ seconds: TimeInterval = 0.06) async {
        try? await Task.sleep(for: .seconds(seconds))
    }
}

/// A drag as AppKit describes it to a view, with one text on its own pasteboard.
final class DragInfo: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    var draggingLocation = NSPoint.zero
    private weak var window: NSWindow?
    /// This run's own: named pasteboards are shared by every app on the Mac.
    private static let board = NSPasteboard.withUniqueName()

    init(_ text: String, in window: NSWindow) {
        draggingPasteboard = Self.board
        self.window = window
        super.init()
        Self.board.clearContents()
        Self.board.setString(text, forType: SidebarDragItem.pasteboardType)
    }

    var draggingDestinationWindow: NSWindow? { window }
    /// What SwiftUI's drags allow (measured): a drop that answers `.move` is refused.
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any],
        using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
}
