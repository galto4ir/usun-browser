import AppKit
import Combine
import SwiftUI
import UsunCore

/// One pane: an opaque rounded card with a tab's page and docked DevTools
/// (`TabContentView`), the start page over a blank tab, its crash panel and, when focused
/// among several panes, a ring.
final class PaneView: NSView {
    let tabID: String
    private let content = TabContentView()
    private let startModel = StartPageModel()
    private let start: NSHostingView<StartPageView>
    let historyModel = HistoryPageModel()
    private let history: NSHostingView<HistoryPageView>
    private let crash: NSHostingView<CrashedTabPanel>
    private let ring = RingView()
    private let findBar = FindBarView()
    private weak var model: TabViewModel?
    /// The bound tab's address (nil without one).
    var boundURL: String? { model?.record.url }
    private var sinks: [AnyCancellable] = []

    init(tabID: String, startPage provider: StartPageProvider?, history historyProvider: HistoryPageProvider?) {
        self.tabID = tabID
        startModel.provider = provider
        startModel.tabID = tabID
        historyModel.provider = historyProvider
        start = OverlayHostingView(rootView: StartPageView(model: startModel))
        history = OverlayHostingView(rootView: HistoryPageView(model: historyModel))
        crash = OverlayHostingView(rootView: CrashedTabPanel(isShown: false, onReload: {}))
        // The pane sizes them (their content would otherwise set a size of its own and push
        // them off the pane's edges).
        start.sizingOptions = []
        history.sizingOptions = []
        crash.sizingOptions = []
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        layer?.backgroundColor = Theme.nsBackground.cgColor
        startModel.onOpen = { [weak self] url in self?.model?.open(url) }
        historyModel.onOpen = { [weak self] url, newTab in
            guard let model = self?.model else { return }
            if newTab, let url = URL(string: url) {
                model.onWantsNewTab?(model, url, false)
            } else {
                model.open(url)
            }
        }
        // Subview order: the page, then the start or History page, the crash panel and the
        // ring above it.
        for view in [content, start, history, crash, ring] as [NSView] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        addSubview(findBar, positioned: .below, relativeTo: ring)
        findBar.onReturnFocus = { [weak self] in self?.model?.onWantsPageFocus?() }
        crash.isHidden = true
        start.isHidden = true
        history.isHidden = true
        ring.isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The find bar stays at the top right, clear of the page's scrollbar; narrower in a narrow pane.
    override func layout() {
        super.layout()
        let size = FindBarView.size
        let width = min(size.width, max(bounds.width - 36, 0))
        findBar.frame = NSRect(x: bounds.maxX - 24 - width, y: bounds.maxY - 12 - size.height, width: width, height: size.height)
    }

    /// Shows `model`'s page and follows its DevTools and crashes.
    func bind(_ model: TabViewModel?) {
        guard model !== self.model || sinks.isEmpty else { layOutTab(); return }
        self.model = model
        sinks = []
        crash.isHidden = true
        start.isHidden = true
        history.isHidden = true
        layOutTab()
        findBar.bind(model?.find)
        guard let model else { return }
        sinks.append(model.$devToolsRevision.dropFirst().sink { [weak self] _ in
            // After the change is published (the tab has updated its state by then).
            DispatchQueue.main.async { self?.layOutTab() }
        })
        sinks.append(model.$isCrashed.sink { [weak self] crashed in
            guard let self else { return }
            self.updateCrashPanel(crashed: crashed)
            self.crash.isHidden = !crashed
        })
        sinks.append(model.$record.map { $0.url.isEmpty || $0.url == "about:blank" }.removeDuplicates()
            .sink { [weak self] blank in
                guard let self else { return }
                if blank { self.startModel.refresh() }
                self.start.isHidden = !blank
            })
        sinks.append(model.$record.map { InternalPage(url: $0.url) == .history }.removeDuplicates()
            .sink { [weak self] shown in
                guard let self else { return }
                if shown { self.historyModel.reload() }
                self.history.isHidden = !shown

            })
    }

    /// The crash screen's Reload, and its Report link when the page really crashed (read
    /// after the crash: `lastCrash` is set before `isCrashed` publishes).
    /// Built only while the page has crashed: the panel's planet drifts forever, and a hidden
    /// hosting view still runs its animation (every pane redrew it each frame).
    private func updateCrashPanel(crashed: Bool) {
        guard crashed else {
            if crash.rootView.isShown { crash.rootView = CrashedTabPanel(isShown: false, onReload: {}) }
            return
        }
        let report = model?.lastCrash
        crash.rootView = CrashedTabPanel(
            onReload: { [weak self] in self?.model?.tab?.reload() },
            onReport: report.map { report in
                { [weak self] in
                    guard let model = self?.model else { return }
                    model.onWantsNewTab?(model, report.issueURL, false)
                }
            }
        )
    }

    /// Puts the tab's page (and docked DevTools) in the card. The page lives inside
    /// `content`, so the crash panel and the ring, later siblings of `content`, stay above it.
    func layOutTab() {
        let tab = model?.tab
        content.show(page: tab?.view, devTools: tab?.dockedDevToolsView,
                     inspectedPageBounds: tab?.devToolsInspectedPageBounds ?? .zero)
    }

    var showsFocusRing = false {
        didSet { ring.isHidden = !showsFocusRing }
    }

    /// Puts the keyboard in the start page's search field; false when the tab isn't blank.
    func focusStartPage(nudge: Bool = false) -> Bool {
        guard !start.isHidden, let window else { return false }
        window.makeFirstResponder(start)
        startModel.focus(nudge: nudge)
        return true
    }

    /// Puts the keyboard in the page Usun draws over the tab (the start page's or the
    /// History page's search); false when it shows a web page.
    func focusOverlay() -> Bool {
        if focusStartPage() { return true }
        guard !history.isHidden, let window else { return false }
        window.makeFirstResponder(history)
        historyModel.focus()
        return true
    }

    /// Lets the page go: the next pane that shows the tab adds it to itself.
    func release() {
        sinks = []
        model = nil
        findBar.bind(nil)
        content.show(page: nil, devTools: nil, inspectedPageBounds: .zero)
    }
}

/// The focused pane's Astral Blue ring, drawn above the page; clicks go through it.
private final class RingView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1.5
        layer?.borderColor = NSColor(srgbRed: 0, green: 0xC2 / 255.0, blue: 1, alpha: 1).cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The empty pane of ⌘D/⇧⌘D, until the command bar picks what it shows.
struct PlaceholderPane: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "rectangle.split.2x1")
                .font(.system(size: 26))
                .foregroundColor(Theme.muted)
            Text("Pick a tab or type an address")
                .font(Theme.ui(13))
                .foregroundColor(Theme.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}

/// The content area: the panes of `layout` (`SplitFrames`, top-left origin) and the gaps
/// between them, which are the dividers (drag to resize, double-click to equalize).
final class SplitContentView: NSView {
    static let gap = Theme.contentInset

    /// A divider drag ended, or a double-click equalized: the new layout.
    var onResize: ((SplitLayout) -> Void)?
    /// Blank tabs' start pages get their sites and search from here.
    weak var startPage: StartPageProvider?
    /// History pages (chrome://history tabs) read and change the history here.
    weak var historyProvider: HistoryPageProvider?

    /// The shown layout (a property named `layout` would clash with NSView's `layout()`).
    private(set) var splitLayout: SplitLayout?
    private var focusedID: String?
    /// While a divider is dragged: the layout the drag started from. Showing that layout
    /// again (a title changed) keeps the dragged one; any other layout ends the drag.
    private var dragBase: SplitLayout?
    private var panes: [String: NSView] = [:]
    /// ⌘L on a blank tab: its start page's search field takes the keyboard (false: not blank).
    func focusStartPage(_ tabID: String, nudge: Bool = false) -> Bool {
        (panes[tabID] as? PaneView)?.focusStartPage(nudge: nudge) ?? false
    }

    /// The keyboard to the start or History page over the tab, if it shows one.
    func focusOverlay(_ tabID: String) -> Bool {
        (panes[tabID] as? PaneView)?.focusOverlay() ?? false
    }

    /// Every shown History page reads the history again (it was cleared).
    func reloadHistoryPages() {
        for case let pane as PaneView in panes.values { pane.historyModel.reload() }
    }

    /// The History page shown over the tab (smoke tests), or nil.
    func historyPage(_ tabID: String) -> HistoryPageModel? {
        guard let pane = panes[tabID] as? PaneView, InternalPage(url: pane.boundURL ?? "") == .history else { return nil }
        return pane.historyModel
    }

    /// Where the panes and dividers are; nil with nothing shown.
    private(set) var frames: SplitFrames?

    override var isFlipped: Bool { true }
    /// A divider under the transparent title bar is dragged, not the window.
    override var mouseDownCanMoveWindow: Bool { false }

    /// Shows `layout` (nil: nothing), its panes bound to `model(id)`. A pane that stays in
    /// the layout keeps its view, and so its page view stays where it is.
    func show(layout: SplitLayout?, focusedID: String?, model: (String) -> TabViewModel?) {
        if let dragBase, layout == dragBase {
            // The state's layout hasn't changed: the drag goes on with its own.
        } else {
            dragBase = nil
            splitLayout = layout
        }
        self.focusedID = focusedID
        let ids = Set(layout?.tabIDs ?? [])
        for (id, view) in panes where !ids.contains(id) {
            (view as? PaneView)?.release()
            view.removeFromSuperview()
            panes[id] = nil
        }
        for id in layout?.tabIDs ?? [] {
            if panes[id] == nil {
                let view: NSView = id == SplitLayout.placeholderID
                    ? NSHostingView(rootView: PlaceholderPane())
                    : PaneView(tabID: id, startPage: startPage, history: historyProvider)
                if id == SplitLayout.placeholderID {
                    view.wantsLayer = true
                    view.layer?.cornerRadius = 8
                    view.layer?.masksToBounds = true
                }
                addSubview(view)
                panes[id] = view
            }
            (panes[id] as? PaneView)?.bind(model(id))
        }
        let several = (layout?.paneCount ?? 0) > 1
        for (id, view) in panes {
            (view as? PaneView)?.showsFocusRing = several && id == focusedID
        }
        // layout() updates the cursor rects if the dividers moved.
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let splitLayout else { frames = nil; return }
        let old = movableDividers
        let frames = SplitFrames.compute(splitLayout, in: bounds, gap: Self.gap)
        self.frames = frames
        for pane in frames.panes {
            panes[pane.tabID]?.frame = pane.rect
        }
        if movableDividers != old { window?.invalidateCursorRects(for: self) }
    }

    /// The dividers that can be dragged: none while the empty pane is shown (the list
    /// refuses a layout with it in, so such a drag could never be kept).
    private var movableDividers: [SplitFrames.Divider] {
        guard let splitLayout, !splitLayout.contains(SplitLayout.placeholderID) else { return [] }
        return frames?.dividers ?? []
    }

    /// The pane under a point in window coordinates.
    func pane(atWindowPoint point: NSPoint) -> String? {
        frames?.pane(at: convert(point, from: nil))
    }

    func paneFrame(_ id: String) -> CGRect? {
        frames?.panes.first { $0.tabID == id }?.rect
    }

    override func resetCursorRects() {
        for divider in movableDividers {
            addCursorRect(divider.rect, cursor: divider.axis == .row ? .resizeLeftRight : .resizeUpDown)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let start = convert(event.locationInWindow, from: nil)
        guard let layout = splitLayout, let divider = frames?.divider(at: start),
              movableDividers.contains(divider) else { return super.mouseDown(with: event) }
        if event.clickCount == 2 {
            onResize?(layout.equalizing(at: divider.path))
            return
        }
        var current = layout
        dragBase = layout
        defer { dragBase = nil }
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            // A different layout was shown meanwhile (the list changed): it wins, and this
            // drag ends without a resize.
            guard dragBase != nil, splitLayout == current else { return }
            let point = convert(next.locationInWindow, from: nil)
            let moved = divider.axis == .row ? point.x - start.x : point.y - start.y
            current = layout.movingDivider(at: divider.path, index: divider.index,
                                           by: divider.length > 0 ? Double(moved / divider.length) : 0)
            splitLayout = current
            needsLayout = true
            layoutSubtreeIfNeeded()
            if next.type == .leftMouseUp { break }
        }
        // The drag is over: whatever the state shows next (a refused resize included) wins.
        dragBase = nil
        // A click without a move (also the first click of a double-click) changes nothing.
        if current != layout { onResize?(current) }
    }
}

/// Covers the content area during a sidebar tab drag (`TabDragTracker`): pages are drag
/// destinations themselves, so a drop on them never reaches `SplitContentView`. Shows
/// the band of the pane edge under the pointer and drops the tab there. The shown tab can't
/// go beside itself: dropped anywhere on its own page, it gets a new window, or, as a pane
/// of a split, moves to that edge of the split.
final class DropOverlayView: NSView {
    /// The pane frames to aim at (the content view's, same coordinates); nil: none.
    var frames: () -> SplitFrames? = { nil }
    /// Whether that tab may go beside that pane.
    var canDrop: (_ tabID: String, _ paneID: String, _ edge: SplitEdge) -> Bool = { _, _, _ in false }
    var onDrop: ((_ tabID: String, _ paneID: String, _ edge: SplitEdge) -> Void)?

    /// Whether that tab, dropped on its own page, can get a new window.
    var canMoveToNewWindow: (_ tabID: String) -> Bool = { _ in false }
    var onMoveToNewWindow: ((_ tabID: String, _ screenPoint: NSPoint) -> Void)?

    private let band = NSView()
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([SidebarDragItem.pasteboardType])
        band.wantsLayer = true
        band.layer?.backgroundColor = NSColor(srgbRed: 0, green: 0xC2 / 255.0, blue: 1, alpha: 0.25).cgColor
        band.layer?.cornerRadius = 8
        band.isHidden = true
        addSubview(band)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHidden: Bool {
        didSet { if isHidden { band.isHidden = true } }
    }

    /// `edge` nil: the tab is over its own page, for a new window.
    private func target(_ info: NSDraggingInfo) -> (tabID: String, paneID: String, edge: SplitEdge?, rect: CGRect)? {
        guard case .tab(let tabID)? = TabDragTracker.shared.item else { return nil }
        let point = convert(info.draggingLocation, from: nil)
        guard let pane = frames()?.panes.first(where: { $0.rect.contains(point) }),
              pane.tabID != SplitLayout.placeholderID else { return nil }
        if pane.tabID == tabID, canMoveToNewWindow(tabID) { return (tabID, tabID, nil, pane.rect) }
        guard let edge = SplitFrames.dropEdge(at: point, in: pane.rect),
              canDrop(tabID, pane.tabID, edge) else { return nil }
        var rect = pane.tabID == tabID ? bounds : pane.rect
        switch edge {
        case .left: rect.size.width /= 2
        case .right: rect.origin.x += rect.width / 2; rect.size.width /= 2
        case .top: rect.size.height /= 2
        case .bottom: rect.origin.y += rect.height / 2; rect.size.height /= 2
        }
        return (tabID, pane.tabID, edge, rect)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let target = target(sender) else { band.isHidden = true; return [] }
        band.frame = target.rect
        band.isHidden = false
        // SwiftUI's drags only allow a copy; AppKit refuses a drop that answers anything else.
        return sender.draggingSourceOperationMask.contains(.move) ? .move : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { band.isHidden = true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        band.isHidden = true
        guard let target = target(sender) else { return false }
        if let edge = target.edge {
            onDrop?(target.tabID, target.paneID, edge)
        } else if let point = window?.convertPoint(toScreen: sender.draggingLocation) {
            // Not inside AppKit's drop: the page leaves this window.
            DispatchQueue.main.async { [weak self] in self?.onMoveToNewWindow?(target.tabID, point) }
        }
        TabDragTracker.shared.ended()
        return true
    }
}
