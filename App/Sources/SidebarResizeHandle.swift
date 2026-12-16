import AppKit

/// The sidebar's right edge, as in Arc: a thin strip with the resize cursor. Dragging it
/// reports the change in width since the drag began (`onDrag`, then `onEnd`); a double
/// click asks for the standard width (`onReset`). It draws nothing.
final class SidebarResizeHandle: NSView {
    var onDrag: ((CGFloat) -> Void)?
    var onEnd: (() -> Void)?
    var onReset: (() -> Void)?

    private var startX: CGFloat?

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    // A click here is for the handle, even in an inactive window.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            startX = nil
            onReset?()
            return
        }
        startX = event.locationInWindow.x
    }

    override func mouseDragged(with event: NSEvent) {
        guard let startX else { return }
        onDrag?(event.locationInWindow.x - startX)
    }

    override func mouseUp(with event: NSEvent) {
        guard startX != nil else { return }
        startX = nil
        onEnd?()
    }
}
