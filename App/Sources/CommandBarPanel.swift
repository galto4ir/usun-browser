import AppKit
import Combine
import SwiftUI

/// The command bar's window: borderless, transparent around the SwiftUI bar, able to
/// become key (borderless windows can't by default).
final class CommandBarPanel: NSPanel {
    var onCancel: (() -> Void)?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: CommandBarView.width, height: CommandBarView.fieldHeight),
                   styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Esc when the field doesn't take it.
    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

/// Shows one command bar over a browser window: a child window (it moves with the
/// window), 720 pt wide, in the middle of the window (a list of five results is centered;
/// the top stays put as the list grows), as tall as its rows.
/// It closes on Esc, after a choice, when it loses focus, or when the owner calls close().
final class CommandBarController: NSObject, NSWindowDelegate {
    let model: CommandBarModel
    var onClose: (() -> Void)?

    private let panel = CommandBarPanel()
    private weak var parent: NSWindow?
    private var itemsSink: AnyCancellable?
    private var isClosed = false

    init(model: CommandBarModel, parent: NSWindow) {
        self.model = model
        self.parent = parent
        super.init()
        let hosting = NSHostingView(rootView: CommandBarView(model: model))
        hosting.sizingOptions = []  // fit() decides the size
        panel.contentView = hosting
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }
        model.onCancel = { [weak self] in self?.close() }
        // Resized in the same turn as the rows change (with the new count: @Published sends
        // before the change), so the panel and its rows are never drawn out of step.
        itemsSink = model.$items.dropFirst().sink { [weak self] items in
            self?.fit(rows: items.count)
        }
    }

    /// True while the bar has the keyboard.
    var isKey: Bool { panel.isKeyWindow }

    /// True while the bar is on screen.
    var isShown: Bool { panel.isVisible }

    func show() {
        guard let parent, !isClosed else { return }
        fit(rows: model.items.count)
        parent.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
    }

    /// Closes the bar. If it had the keyboard, the browser window gets it back.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        let hadKeyboard = panel.isKeyWindow
        itemsSink = nil
        model.onCancel = nil
        model.onChoose = nil
        panel.onCancel = nil
        panel.delegate = nil
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        if hadKeyboard, let parent, parent.isVisible { parent.makeKey() }
        onClose?()
    }

    func windowDidResignKey(_ notification: Notification) {
        close()  // a click elsewhere
    }

    private func fit(rows: Int? = nil) {
        guard let parent, !isClosed else { return }
        let height = CommandBarView.height(rows: rows ?? model.items.count)
        let frame = parent.frame
        // Centered: a list of `centeredRows` results sits in the middle of the window. The
        // top stays put while the list grows and shrinks below it.
        let centered = CommandBarView.height(rows: CommandBarView.centeredRows)
        let top = min(frame.maxY - 40, frame.midY + centered / 2)
        panel.setFrame(NSRect(x: frame.midX - CommandBarView.width / 2, y: top - height,
                              width: CommandBarView.width, height: height), display: true)
        panel.invalidateShadow()
    }
}
