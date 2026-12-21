import AppKit
import SwiftUI

/// Borderless, transparent window over a browser window's content: the dim layer and the
/// card. A child window (it moves with the browser window); it can become key.
final class WelcomePanel: NSPanel {
    var onCancel: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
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
            Rectangle().fill(.ultraThinMaterial)
            Theme.background.opacity(0.55)
            WelcomeCard(model: model)
        }
        .ignoresSafeArea()
        // Clicks on the dim layer do nothing.
        .contentShape(Rectangle())
        .onTapGesture {}
    }
}

/// Shows one welcome or import card over a browser window, sized to its content area and
/// kept there while the window resizes. Closes with its window.
final class WelcomePanelController: NSObject {
    let model: ImportFlowModel
    private let panel = WelcomePanel()
    private weak var parent: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private(set) var isClosed = false
    var onClose: (() -> Void)?

    init(model: ImportFlowModel, parent: NSWindow) {
        self.model = model
        self.parent = parent
        super.init()
        panel.contentView = NSHostingView(rootView: WelcomeOverlay(model: model))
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

    var isShown: Bool { panel.isVisible }

    func show() {
        guard let parent, !isClosed else { return }
        fit()
        parent.addChildWindow(panel, ordered: .above)
        panel.alphaValue = 0
        if SmokeRunner.isConfigured { panel.orderFront(nil) } else { panel.makeKeyAndOrderFront(nil) }
        NSAnimationContext.runAnimationGroup { $0.duration = Theme.reduceMotion ? 0 : 0.25; panel.animator().alphaValue = 1 }
    }

    /// Closes the card; the browser window gets the keyboard back.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        panel.onCancel = nil
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        if let parent, parent.isVisible, !SmokeRunner.isConfigured { parent.makeKey() }
        onClose?()
    }

    /// Covers the parent's content area (below the title bar's traffic lights row is fine:
    /// the window is full-size content).
    private func fit() {
        guard let parent, !isClosed else { return }
        let content = parent.contentRect(forFrameRect: parent.frame)
        panel.setFrame(content, display: true)
    }
}
