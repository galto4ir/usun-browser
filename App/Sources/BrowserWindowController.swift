import AppKit
import Combine
import SwiftUI
import UsunCore

/// One browser window: tinted frame, the sidebar on the left and the selected tab's web
/// view inset on the right (or the "no tabs" / "page crashed" panels).
final class BrowserWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    let state: WindowState
    var onClose: (() -> Void)?

    private static let autosaveName = "UsunBrowserWindow"
    private let webContainer = NSView()
    private let emptyPanel: NSHostingView<EmptyTabsPanel>
    private let crashPanel: NSHostingView<CrashedTabPanel>
    private var sidebarWidth: NSLayoutConstraint?
    private var webLeading: NSLayoutConstraint?
    private var crashSink: AnyCancellable?
    private var titleSink: AnyCancellable?
    private var sidebarSink: AnyCancellable?

    init(state: WindowState) {
        self.state = state
        emptyPanel = NSHostingView(rootView: EmptyTabsPanel { [weak state] in state?.newTabForTyping() })
        crashPanel = NSHostingView(rootView: CrashedTabPanel { [weak state] in state?.selected?.tab?.reload() })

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

        if state.isSaved {
            // The main window remembers its size and place.
            window.setFrameAutosaveName(Self.autosaveName)
            if !window.setFrameUsingName(Self.autosaveName) { window.center() }
        } else if let key = NSApp.keyWindow {
            // Extra windows cascade from the current one.
            window.setFrameTopLeftPoint(NSPoint(x: key.frame.minX + 24, y: key.frame.maxY - 24))
        } else {
            window.center()
        }

        state.onSelectionChange = { [weak self] model in self?.show(model) }
        sidebarSink = state.$sidebarVisible.dropFirst().sink { [weak self] visible in
            self?.setSidebar(visible: visible)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    private func makeContent() -> NSView {
        let root = NSView()
        let background = NSHostingView(rootView: ProfileBackground(accent: Theme.defaultAccent))
        let sidebar = NSHostingView(rootView: SidebarView(state: state))
        sidebar.sizingOptions = []  // the width constraint decides (0 when hidden)
        sidebar.wantsLayer = true
        sidebar.layer?.masksToBounds = true

        webContainer.wantsLayer = true
        webContainer.layer?.cornerRadius = 8
        webContainer.layer?.masksToBounds = true

        for view in [background, sidebar, webContainer] {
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
        let leading = webContainer.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor)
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

            leading,
            webContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -inset),
            webContainer.topAnchor.constraint(equalTo: root.topAnchor, constant: inset),
            webContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -inset),
        ])
        return root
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

    private func setSidebar(visible: Bool) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            sidebarWidth?.animator().constant = visible ? Theme.sidebarWidth : 0
            webLeading?.animator().constant = visible ? 0 : Theme.contentInset
        }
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
        default:
            return true
        }
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        // Save first: the browsers closing below must not change the saved tabs.
        state.shutDown()
        for model in state.models.values {
            model.tab?.close()
        }
        // Let AppKit finish closing before the owner drops this controller.
        DispatchQueue.main.async { [weak self] in
            self?.onClose?()
        }
    }
}
