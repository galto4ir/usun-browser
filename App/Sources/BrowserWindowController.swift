import AppKit
import Combine
import SwiftUI
import UsunCore

/// One browser window: frame tinted in the shown profile's color, the sidebar (tabs and
/// profile icons) on the left and the selected tab's web view inset on the right (or the
/// "no tabs" / "page crashed" panels). It shows its session's current profile and
/// rebinds on every switch.
final class BrowserWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    let session: WindowSession
    /// The shown profile's tabs (menu actions act on these).
    var state: WindowState { session.current }

    var onClose: (() -> Void)?
    var onNewProfile: (() -> Void)?
    var onEditProfile: ((String) -> Void)?
    var onDeleteProfile: ((String) -> Void)?

    private static let autosaveName = "UsunBrowserWindow"
    private let webContainer = NSView()
    private let emptyPanel: NSHostingView<EmptyTabsPanel>
    private let crashPanel: NSHostingView<CrashedTabPanel>
    private let revealEdge = EdgeHoverView()
    private let sidebarHover = HoverTracker()
    private var sidebarHost: NSView?
    private var sidebarWidth: NSLayoutConstraint?
    private var webLeading: NSLayoutConstraint?
    private var crashSink: AnyCancellable?
    private var titleSink: AnyCancellable?
    private var sidebarSink: AnyCancellable?
    private weak var boundState: WindowState?
    private var swipeMonitor: Any?
    private var swipeDistance: CGFloat = 0
    private var sidebarRevealedOverPage = false

    init(session: WindowSession) {
        self.session = session
        emptyPanel = NSHostingView(rootView: EmptyTabsPanel { [weak session] in
            session?.current.newTabForTyping()
        })
        crashPanel = NSHostingView(rootView: CrashedTabPanel { [weak session] in
            session?.current.selected?.tab?.reload()
        })

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Usun Browser"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Theme.nsBackground
        window.appearance = NSAppearance(named: .darkAqua)
        window.minSize = NSSize(width: 640, height: 400)
        window.isReleasedWhenClosed = false

        super.init(window: window)
        window.delegate = self
        window.contentView = makeContent()

        if session.isSaved {
            // The main window remembers its size and place.
            window.setFrameAutosaveName(Self.autosaveName)
            if !window.setFrameUsingName(Self.autosaveName) { window.center() }
        } else if let key = NSApp.keyWindow {
            // Extra windows cascade from the current one.
            window.setFrameTopLeftPoint(NSPoint(x: key.frame.minX + 24, y: key.frame.maxY - 24))
        } else {
            window.center()
        }

        session.onSwitch = { [weak self] state in self?.bind(state) }
        bind(session.current)
        swipeMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.handleScroll(event) ?? event
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    private func makeContent() -> NSView {
        let root = NSView()
        let background = NSHostingView(rootView: SessionBackground(session: session, profiles: session.profiles))
        let sidebar = NSHostingView(rootView: SessionSidebar(
            session: session,
            profiles: session.profiles,
            onNewProfile: { [weak self] in self?.onNewProfile?() },
            onEditProfile: { [weak self] id in self?.onEditProfile?(id) },
            onDeleteProfile: { [weak self] id in self?.onDeleteProfile?(id) }
        ))
        sidebar.sizingOptions = []  // the width constraint decides (0 when hidden)
        sidebar.wantsLayer = true
        sidebar.layer?.masksToBounds = true
        sidebarHost = sidebar
        sidebarHover.onExit = { [weak self] in self?.hideSidebarOverPage() }
        sidebar.addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: sidebarHover, userInfo: nil
        ))

        revealEdge.onEnter = { [weak self] in self?.revealSidebarOverPage() }
        revealEdge.isHidden = true

        webContainer.wantsLayer = true
        webContainer.layer?.cornerRadius = 8
        webContainer.layer?.masksToBounds = true

        // Order matters: the sidebar sits above the page so it can slide out over it.
        for view in [background, webContainer, sidebar, revealEdge] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        for panel in [emptyPanel as NSView, crashPanel] {
            panel.translatesAutoresizingMaskIntoConstraints = false
            panel.isHidden = true
            webContainer.addSubview(panel)
            NSLayoutConstraint.activate([
                panel.leadingAnchor.constraint(equalTo: webContainer.leadingAnchor),
                panel.trailingAnchor.constraint(equalTo: webContainer.trailingAnchor),
                panel.topAnchor.constraint(equalTo: webContainer.topAnchor),
                panel.bottomAnchor.constraint(equalTo: webContainer.bottomAnchor),
            ])
        }

        let inset = Theme.contentInset
        let width = sidebar.widthAnchor.constraint(equalToConstant: Theme.sidebarWidth)
        // The page starts after the sidebar; with the sidebar hidden it keeps the inset.
        let leading = webContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Theme.sidebarWidth)
        sidebarWidth = width
        webLeading = leading
        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            background.topAnchor.constraint(equalTo: root.topAnchor),
            background.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            width,

            revealEdge.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            revealEdge.topAnchor.constraint(equalTo: root.topAnchor),
            revealEdge.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            revealEdge.widthAnchor.constraint(equalToConstant: 6),

            leading,
            webContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -inset),
            webContainer.topAnchor.constraint(equalTo: root.topAnchor, constant: inset),
            webContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -inset),
        ])
        return root
    }

    /// Shows `state`'s tabs: its selected tab now, and every later selection change.
    private func bind(_ state: WindowState) {
        if let old = boundState, old !== state {
            old.onSelectionChange = nil
        }
        boundState = state
        state.onSelectionChange = { [weak self] model in self?.show(model) }
        sidebarSink = state.$sidebarVisible.dropFirst().removeDuplicates().sink { [weak self] visible in
            self?.setSidebar(visible: visible)
        }
        show(state.selected)
    }

    /// Puts the selected tab's view in the content area (below the panels).
    private func show(_ model: TabViewModel?) {
        for view in webContainer.subviews where view !== emptyPanel && view !== crashPanel {
            view.removeFromSuperview()
        }
        if let view = model?.tab?.view {
            view.frame = webContainer.bounds
            view.autoresizingMask = [.width, .height]
            webContainer.addSubview(view, positioned: .below, relativeTo: emptyPanel)
        }
        emptyPanel.isHidden = model != nil
        crashPanel.isHidden = true
        crashSink = model?.$isCrashed.sink { [weak self] crashed in
            self?.crashPanel.isHidden = !crashed
        }
        // The window title (Window menu, Mission Control) follows the tab's title.
        window?.title = "Usun Browser"
        titleSink = model?.$record.map(\.displayTitle).removeDuplicates().sink { [weak self] title in
            self?.window?.title = title.isEmpty ? "Usun Browser" : title
        }
    }

    // MARK: Sidebar

    private func setSidebar(visible: Bool) {
        sidebarRevealedOverPage = false
        revealEdge.isHidden = visible
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            sidebarWidth?.animator().constant = visible ? Theme.sidebarWidth : 0
            webLeading?.animator().constant = visible ? Theme.sidebarWidth : Theme.contentInset
        }
    }

    /// The pointer reached the left edge while the sidebar is hidden: slide it out over
    /// the page (the page doesn't move).
    private func revealSidebarOverPage() {
        guard !state.sidebarVisible, !sidebarRevealedOverPage else { return }
        sidebarRevealedOverPage = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            sidebarWidth?.animator().constant = Theme.sidebarWidth
        }
    }

    /// The pointer left the slid-out sidebar: slide it back.
    private func hideSidebarOverPage() {
        guard sidebarRevealedOverPage, !state.sidebarVisible else { return }
        sidebarRevealedOverPage = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            sidebarWidth?.animator().constant = 0
        }
    }

    // MARK: Profiles

    private func switchProfile(to id: String) {
        withAnimation(.easeInOut(duration: 0.25)) {
            _ = session.switchTo(id)
        }
    }

    /// A two-finger horizontal swipe on the sidebar switches profile: fingers moving left
    /// show the next profile, right the previous one. Mostly-horizontal trackpad scrolls on
    /// the sidebar are taken; everything else passes on.
    private func handleScroll(_ event: NSEvent) -> NSEvent? {
        guard event.window === window, event.hasPreciseScrollingDeltas, let sidebarHost,
              sidebarHost.frame.width > 0,
              sidebarHost.bounds.contains(sidebarHost.convert(event.locationInWindow, from: nil))
        else { return event }
        // Movement of the fingers, whatever the "natural scrolling" setting is.
        let fingers = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
        switch event.phase {
        case .began:
            swipeDistance = 0
        case .changed:
            swipeDistance += fingers
        case .ended:
            if abs(swipeDistance) > 50, let id = session.profileID(offset: swipeDistance < 0 ? 1 : -1) {
                switchProfile(to: id)
            }
            swipeDistance = 0
        case .cancelled:
            swipeDistance = 0
        default:
            break
        }
        let horizontal = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        return horizontal ? nil : event
    }

    // MARK: Menu actions (reached through the responder chain)

    @objc func usunNewTab(_ sender: Any?) { state.newTabForTyping() }
    @objc func usunOpenLocation(_ sender: Any?) { state.focusAddressField() }
    @objc func usunReopenClosedTab(_ sender: Any?) { state.reopenClosedTab() }
    @objc func usunNextTab(_ sender: Any?) { state.selectNeighbor(offset: 1) }
    @objc func usunPreviousTab(_ sender: Any?) { state.selectNeighbor(offset: -1) }
    @objc func usunToggleSidebar(_ sender: Any?) { state.sidebarVisible.toggle() }
    @objc func usunGoBack(_ sender: Any?) { state.selected?.tab?.goBack() }
    @objc func usunGoForward(_ sender: Any?) { state.selected?.tab?.goForward() }
    @objc func usunReload(_ sender: Any?) { state.selected?.tab?.reload() }
    @objc func usunZoomIn(_ sender: Any?) { state.selected?.tab?.zoom(.zoomIn) }
    @objc func usunZoomOut(_ sender: Any?) { state.selected?.tab?.zoom(.zoomOut) }
    @objc func usunResetZoom(_ sender: Any?) { state.selected?.tab?.zoom(.resetZoom) }

    @objc func usunSelectTabNumber(_ sender: NSMenuItem) {
        state.selectTab(number: sender.tag)
    }

    /// ⌘W closes the selected tab; with no tabs left it closes the window.
    @objc func usunCloseTab(_ sender: Any?) {
        if let id = state.selectedID {
            state.closeTab(id)
        } else {
            window?.performClose(sender)
        }
    }

    @objc func usunNextProfile(_ sender: Any?) {
        if let id = session.profileID(offset: 1) { switchProfile(to: id) }
    }

    @objc func usunPreviousProfile(_ sender: Any?) {
        if let id = session.profileID(offset: -1) { switchProfile(to: id) }
    }

    @objc func usunSelectProfileNumber(_ sender: NSMenuItem) {
        let profiles = session.profiles.profiles
        guard (1...profiles.count).contains(sender.tag) else { return }
        switchProfile(to: profiles[sender.tag - 1].id)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let tab = state.selected
        switch item.action {
        case #selector(usunGoBack(_:)):
            return tab?.canGoBack ?? false
        case #selector(usunGoForward(_:)):
            return tab?.canGoForward ?? false
        case #selector(usunReload(_:)):
            return tab?.isLoaded ?? false
        case #selector(usunZoomIn(_:)):
            return tab?.tab?.canZoom(.zoomIn) ?? false
        case #selector(usunZoomOut(_:)):
            return tab?.tab?.canZoom(.zoomOut) ?? false
        case #selector(usunResetZoom(_:)):
            return tab?.tab?.canZoom(.resetZoom) ?? false
        case #selector(usunReopenClosedTab(_:)):
            return state.canReopenClosedTab
        case #selector(usunNextTab(_:)), #selector(usunPreviousTab(_:)):
            return state.list.all.count > 1
        case #selector(usunSelectTabNumber(_:)):
            return state.list.tab(forShortcut: item.tag) != nil
        case #selector(usunToggleSidebar(_:)):
            item.title = state.sidebarVisible ? "Hide Sidebar" : "Show Sidebar"
            return true
        case #selector(usunNextProfile(_:)), #selector(usunPreviousProfile(_:)):
            return session.profiles.profiles.count > 1
        case #selector(usunSelectProfileNumber(_:)):
            return item.tag <= session.profiles.profiles.count
        default:
            return true
        }
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        if let swipeMonitor {
            NSEvent.removeMonitor(swipeMonitor)
            self.swipeMonitor = nil
        }
        // Save first: the browsers closing below must not change the saved tabs.
        session.shutDown()
        for model in session.allModels {
            model.tab?.close()
        }
        // Let AppKit finish closing before the owner drops this controller.
        DispatchQueue.main.async { [weak self] in
            self?.onClose?()
        }
    }
}

/// A thin strip at the window's left edge. When the sidebar is hidden, the pointer
/// touching it slides the sidebar out. It never takes clicks from the page.
final class EdgeHoverView: NSView {
    var onEnter: (() -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        addTrackingArea(NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        onEnter?()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

/// Owner of the sidebar's tracking area: tells when the pointer leaves the sidebar.
final class HoverTracker: NSObject {
    var onExit: (() -> Void)?

    // Explicit selectors: on a plain NSObject, `@objc func mouseEntered(with:)` would be
    // `mouseEnteredWith:`, and AppKit's `mouseEntered:` would raise "unrecognized selector".
    @objc(mouseEntered:) func mouseEntered(with event: NSEvent) {}

    @objc(mouseExited:) func mouseExited(with event: NSEvent) {
        onExit?()
    }
}
