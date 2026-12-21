import AppKit
import SwiftUI

/// A SwiftUI page laid over the whole of its superview that is often hidden (the start and
/// History pages, the crash panel, the "no tabs" panel). While hidden it keeps its size:
/// following every step of a window or sidebar resize made SwiftUI lay it out and redraw
/// its background on the CPU each frame, though nothing showed it (bench-resize). Shown
/// again, it takes its superview's bounds.
final class OverlayHostingView<Content: View>: NSHostingView<Content> {
    override func setFrameSize(_ newSize: NSSize) {
        guard !isHidden else { return }
        super.setFrameSize(newSize)
    }

    override var isHidden: Bool {
        didSet {
            guard oldValue, !isHidden, let superview, frame != superview.bounds else { return }
            frame = superview.bounds
        }
    }
}
