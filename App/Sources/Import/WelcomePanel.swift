import AppKit
import SwiftUI

/// Borderless, transparent window over a browser window's content: the dim layer and the
/// card. A child window (it moves with the browser window); it can become key.
///
/// While it is key, menu actions nothing in it handles would go on to the browser window
/// behind (the main window): the window commands go to that window on purpose, and the
/// Edit commands stop here (the page behind must not get them). Selected text in the card
/// (its problem lines) still copies: its view comes first in the responder chain.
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

    /// The covered window stays main while the card has the keyboard, so menu items that
    /// reach past the card find that window, not another browser window.
    override func becomeKey() {
        super.becomeKey()
        parent?.makeMain()
    }

    /// Esc: Cancel where the card allows it (File › Import, before importing).
    override func cancelOperation(_ sender: Any?) { onCancel?() }

    // Close Window, Minimize and full screen act on the browser window (closing it closes
    // the card and stops a running import).
    override func performClose(_ sender: Any?) { parent?.performClose(sender) }
    override func performMiniaturize(_ sender: Any?) { parent?.performMiniaturize(sender) }
    override func toggleFullScreen(_ sender: Any?) { parent?.toggleFullScreen(sender) }

    @objc func undo(_ sender: Any?) {}
    @objc func redo(_ sender: Any?) {}
    @objc func cut(_ sender: Any?) {}
    @objc func copy(_ sender: Any?) {}
    @objc func paste(_ sender: Any?) {}
    @objc override func selectAll(_ sender: Any?) {}

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(performClose(_:)), #selector(performMiniaturize(_:)), #selector(toggleFullScreen(_:)):
            return parent?.validateMenuItem(item) ?? false
        case #selector(undo(_:)), #selector(redo(_:)), #selector(cut(_:)), #selector(copy(_:)),
             #selector(paste(_:)), #selector(selectAll(_:)):
            return false
        default:
            return super.validateMenuItem(item)
        }
    }
}

/// The browser window as the overlay follows it: its title strip's height and its corner
/// radius (both 0 in full screen).
private final class WelcomeLayout: ObservableObject {
    @Published var strip: CGFloat = 0
    @Published var cornerRadius: CGFloat = 0
}

/// The whole window, with its rounded corners.
private struct DimShape: Shape {
    var cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadius: cornerRadius, style: .continuous)
    }
}

/// Drags its window's parent (the browser window) on mouse-down; a double click does nothing.
private struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) {
            guard event.clickCount == 1 else { return }
            window?.parent?.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}
}

/// The dim layer (a blur of the browser behind, darkened) over the whole window, its title
/// strip dragging the window, and the card centred below the strip.
private struct WelcomeOverlay: View {
    @ObservedObject var model: ImportFlowModel
    @ObservedObject var layout: WelcomeLayout

    var body: some View {
        let strip = layout.strip
        // No dim (nor clicks) outside the window's rounded corners.
        let dim = DimShape(cornerRadius: layout.cornerRadius)
        ZStack(alignment: .topLeading) {
            // Clicks on the dim layer do nothing (the panel takes them; nothing handles them).
            ZStack {
                dim.fill(.ultraThinMaterial)
                dim.fill(Theme.background.opacity(0.55))
            }
            .contentShape(dim)
            // The welcome screen fills the window (its corners rounded like the window's).
            WelcomeCard(model: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(dim)
            if strip > 0 {
                WindowDragArea()
                    .frame(maxWidth: .infinity).frame(height: strip)
            }
        }
        .ignoresSafeArea()
    }
}

/// Shows one welcome or import card over a browser window (dimming all of it; its title
/// strip still drags the window), sized to it and kept there while the window resizes or goes
/// full screen. Closes with its window; closing mid-import stops the import.
final class WelcomePanelController: NSObject {
    /// The smallest browser window the card fits in, while it is shown.
    static let minimumWindowSize = NSSize(width: 640, height: 600)

    /// A titled window's corner radius (no toolbar). macOS has no public API for it: these
    /// are the system's usual values (macOS 26 rounds windows more than earlier versions).
    static var windowCornerRadius: CGFloat {
        if #available(macOS 26, *) { return 16 }
        return 10
    }

    let model: ImportFlowModel
    private let panel = WelcomePanel()
    private let layout = WelcomeLayout()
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
        let hosting = NSHostingView(rootView: WelcomeOverlay(model: model, layout: layout))
        hosting.sizingOptions = []  // fit() decides the size
        panel.contentView = hosting
        panel.onCancel = { [weak self] in
            guard let self, self.model.mode == .menu,
                  self.model.step == .choose || self.model.step == .customize else { return }
            self.model.finish()
        }
        let center = NotificationCenter.default
        for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
                     NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            observers.append(center.addObserver(forName: name, object: parent, queue: .main) { [weak self] _ in self?.fit() })
        }
        observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: parent, queue: .main) { [weak self] _ in
            self?.close()
        })
        // The covered window never keeps the keyboard (a second launch, picture in picture's
        // Back to Tab, the Window menu, ⌘`): the card takes it back. Not in a smoke run,
        // where the card is never key.
        observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: parent, queue: .main) { [weak self] _ in
            guard let self, !self.isClosed, self.panel.isVisible, !SmokeRunner.isConfigured else { return }
            self.panel.makeKey()
        })
    }

    deinit {
        // Never closed: take the panel off its window without calling onClose.
        guard !isClosed else { return }
        if model.isImportRunning { model.stop() }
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

    /// How long the first launch's "Hello, World" stays before the screen fades away.
    static let helloDuration: TimeInterval = 2.4

    /// Closes the card after its goodbye: at first launch "Hello, World" plays over the
    /// starfield, then the whole screen fades into the browser. File › Import (and smoke
    /// runs) just close.
    func closeWithHello() {
        guard !isClosed else { return }
        guard model.mode == .firstLaunch, !SmokeRunner.isConfigured else { return close() }
        model.sayHello()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.helloDuration) { [weak self] in
            guard let self, !self.isClosed else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = Theme.reduceMotion ? 0.15 : 0.6
                self.panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in self?.close() })
        }
    }

    /// Closes the card; the browser window gets the keyboard back. A running import stops
    /// (after its current step).
    func close() {
        guard !isClosed else { return }
        if model.isImportRunning { model.stop() }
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
        guard parentMinSize == nil else { return }  // already raised (shown before)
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

    /// Covers the whole parent window; the overlay leaves its title strip (none in full screen).
    private func fit() {
        guard let parent, !isClosed else { return }
        let fullScreen = parent.styleMask.contains(.fullScreen)
        layout.strip = fullScreen ? 0 : max(parent.frame.height - parent.contentLayoutRect.height, Theme.titlebarRowHeight)
        layout.cornerRadius = fullScreen ? 0 : Self.windowCornerRadius
        panel.setFrame(parent.frame, display: true)
    }
}
