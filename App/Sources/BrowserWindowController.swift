import AppKit
import SwiftUI
import UsunCore

/// One browser window: tinted frame, sidebar on the left, the tab's web view inset on the right.
final class BrowserWindowController: NSWindowController, NSWindowDelegate {
    let tabModel: TabViewModel
    var onClose: (() -> Void)?
    private var windowIsOpen = true

    init(profile: UBProfileContext, startURL: URL, resolver: AddressResolver) {
        let tab = UBTab(url: startURL.absoluteString, profile: profile)
        tabModel = TabViewModel(tab: tab)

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
        // Plan 1 has one tab per window: if its browser dies on its own, the window goes too.
        tabModel.onTabClosed = { [weak self] in
            DispatchQueue.main.async { self?.tabDidDie() }
        }
        window.contentView = makeContent(tab: tab, resolver: resolver)
        window.setFrameAutosaveName("UsunBrowserWindow")
        if !window.setFrameUsingName("UsunBrowserWindow") {
            window.center()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    private func makeContent(tab: UBTab, resolver: AddressResolver) -> NSView {
        let root = NSView()

        let background = NSHostingView(rootView: ProfileBackground(accent: Theme.defaultAccent))
        let sidebar = NSHostingView(rootView: SidebarView(tab: tabModel, resolver: resolver))
        let web = tab.view
        web.wantsLayer = true
        web.layer?.cornerRadius = 8
        web.layer?.masksToBounds = true

        for view in [background, sidebar, web] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }

        let inset = Theme.contentInset
        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            background.topAnchor.constraint(equalTo: root.topAnchor),
            background.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: Theme.sidebarWidth),

            web.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            web.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -inset),
            web.topAnchor.constraint(equalTo: root.topAnchor, constant: inset),
            web.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -inset),
        ])
        return root
    }

    // MARK: Menu actions (reached through the responder chain)

    @objc func usunGoBack(_ sender: Any?) { tabModel.tab.goBack() }
    @objc func usunGoForward(_ sender: Any?) { tabModel.tab.goForward() }
    @objc func usunReload(_ sender: Any?) { tabModel.tab.reload() }

    private func tabDidDie() {
        guard windowIsOpen, !UBEngine.isQuitting else { return }
        window?.close()
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        windowIsOpen = false
        tabModel.tab.close()
        // Let AppKit finish closing before the owner drops this controller.
        DispatchQueue.main.async { [weak self] in
            self?.onClose?()
        }
    }
}
