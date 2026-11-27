import AppKit
import SwiftUI

/// The empty parts of the sidebar and the window frame behave like a title bar, as in
/// Arc: dragging moves the window, and a double-click does what System Settings ›
/// Desktop & Dock › "Double-click a window's title bar to" says (fill the screen, zoom,
/// minimize, or nothing). Put it behind views: rows and buttons above it keep their clicks.
struct TitlebarArea: NSViewRepresentable {
    func makeNSView(context: Context) -> TitlebarAreaView { TitlebarAreaView() }
    func updateNSView(_ nsView: TitlebarAreaView, context: Context) {}
}

final class TitlebarAreaView: NSView {
    override func mouseDown(with event: NSEvent) {
        guard let window else { return super.mouseDown(with: event) }
        if event.clickCount == 2 {
            TitlebarDoubleClick.perform(on: window)
        } else {
            window.performDrag(with: event)
        }
    }

    override var mouseDownCanMoveWindow: Bool { true }
}

enum TitlebarDoubleClick {
    /// The user's choice ("Fill" on macOS 15 and later, "Maximize" for Zoom, "Minimize",
    /// "None"). Zoom when it is not set, as macOS does.
    static var action: String {
        UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleActionOnDoubleClick"]
            as? String ?? "Maximize"
    }

    static func perform(on window: NSWindow) {
        switch action {
        case "Minimize":
            window.performMiniaturize(nil)
        case "None":
            break
        case "Fill":
            fill(window)
        default:
            window.performZoom(nil)
        }
    }

    /// Fills the screen's visible area; a second double-click puts the window back.
    private static var framesBeforeFill: [ObjectIdentifier: NSRect] = [:]

    private static func fill(_ window: NSWindow) {
        guard let screen = window.screen ?? NSScreen.main else { return }
        let key = ObjectIdentifier(window)
        if window.frame == screen.visibleFrame, let previous = framesBeforeFill.removeValue(forKey: key) {
            window.setFrame(previous, display: true, animate: true)
        } else {
            framesBeforeFill[key] = window.frame
            window.setFrame(screen.visibleFrame, display: true, animate: true)
        }
    }
}
