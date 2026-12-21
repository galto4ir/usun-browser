import AppKit
import SwiftUI

/// Borderless, transparent window over a browser window's content: the dim layer and the
/// card. A child window (it moves with the browser window); it can become key.
final class WelcomePanel: NSPanel {
    var onCancel: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Esc: Cancel where the card allows it (File › Import, before importing).
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// The dim layer (a blur of the browser behind, darkened) with the card centred.
private struct WelcomeOverlay: View {
    @ObservedObject var model: ImportFlowModel

    var body: some View {
        ZStack {
            // Clicks on the dim layer do nothing (the panel takes them; nothing handles them).
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Theme.background.opacity(0.55)
            }
            .contentShape(Rectangle())
            WelcomeCard(model: model)
        }
        .ignoresSafeArea()
    }
}

/// Shows one welcome or import card over a browser window, below its title bar (the traffic
/// lights and window dragging keep working), sized to it and kept there while the window
/// resizes. Closes with its window; closing mid-import stops the import.
final class WelcomePanelController: NSObject {
    /// The smallest browser window the card fits in, while it is shown.
    static let minimumWindowSize = NSSize(width: 640, height: 600)

    let model: ImportFlowModel
    private let panel = WelcomePanel()
    private weak var parent: NSWindow?
    private var observers: [NSObjectProtocol] = []
    /// The browser window's own minimum size, given back on close.
    private var parentMinSize: NSSize?
    private(set) var isClosed = false
    var onClose: (() -> Void)?

    init(model: ImportFlowModel, parent: NSWindow) {
        self.model = model
        self.parent = parent
        super.init()
        let hosting = NSHostingView(rootView: WelcomeOverlay(model: model))
        hosting.sizingOptions = []  // fit() decides the size
        panel.contentView = hosting
        panel.onCancel = { [weak self] in
            guard let self, self.model.mode == .menu,
                  self.model.step == .choose || self.model.step == .customize else { return }
            self.model.finish()
        }
        let center = NotificationCenter.default
        for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification] {
            observers.append(center.addObserver(forName: name, object: parent, queue: .main) { [weak self] _ in self?.fit() })
        }
        observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: parent, queue: .main) { [weak self] _ in
            self?.close()
        })
    }

    deinit {
        // Never closed: take the panel off its window without calling onClose.
        guard !isClosed else { return }
        observers.forEach(NotificationCenter.default.removeObserver)
        restoreParentMinSize()
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    var isShown: Bool { panel.isVisible }

    func show() {
        guard let parent, !isClosed else { return }
        makeRoom(in: parent)
        fit()
        panel.alphaValue = 0
        parent.addChildWindow(panel, ordered: .above)
        if SmokeRunner.isConfigured { panel.orderFront(nil) } else { panel.makeKeyAndOrderFront(nil) }
        NSAnimationContext.runAnimationGroup { $0.duration = Theme.reduceMotion ? 0 : 0.25; panel.animator().alphaValue = 1 }
    }

    /// Closes the card; the browser window gets the keyboard back. A running import stops
    /// (after its current step).
    func close() {
        guard !isClosed else { return }
        if model.step == .importing { model.stop() }
        isClosed = true
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        panel.onCancel = nil
        restoreParentMinSize()
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        if let parent, parent.isVisible, !SmokeRunner.isConfigured { parent.makeKey() }
        onClose?()
    }

    /// Keeps the browser window at least `minimumWindowSize` while the card is shown: raises
    /// its minimum size and grows it if it is smaller (top edge kept, inside the screen).
    private func makeRoom(in parent: NSWindow) {
        let old = parent.minSize
        parentMinSize = old
        let minimum = Self.minimumWindowSize
        parent.minSize = NSSize(width: max(old.width, minimum.width), height: max(old.height, minimum.height))
        var frame = parent.frame
        guard frame.width < minimum.width || frame.height < minimum.height else { return }
        let top = frame.maxY
        frame.size.width = max(frame.width, minimum.width)
        frame.size.height = max(frame.height, minimum.height)
        frame.origin.y = top - frame.height
        if let visible = (parent.screen ?? NSScreen.main)?.visibleFrame {
            frame.size.width = min(frame.width, visible.width)
            frame.size.height = min(frame.height, visible.height)
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        }
        parent.setFrame(frame, display: true, animate: false)
    }

    private func restoreParentMinSize() {
        guard let old = parentMinSize else { return }
        parentMinSize = nil
        parent?.minSize = old
    }

    /// Covers the parent window below its title bar strip.
    private func fit() {
        guard let parent, !isClosed else { return }
        let frame = parent.frame
        var titlebarHeight = frame.height - parent.contentLayoutRect.height
        if titlebarHeight <= 0 { titlebarHeight = Theme.titlebarRowHeight }
        panel.setFrame(NSRect(x: frame.minX, y: frame.minY, width: frame.width,
                              height: max(0, frame.height - titlebarHeight)), display: true)
    }
}
