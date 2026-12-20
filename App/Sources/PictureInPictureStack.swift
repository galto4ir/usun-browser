import AppKit
import SwiftUI
import UsunCore

/// Every tab with a video in the picture-in-picture window, in the order they went there
/// (any window, any profile). TabViewModel keeps it up to date.
final class PictureInPictureTracker: ObservableObject {
    static let shared = PictureInPictureTracker()

    @Published private(set) var models: [TabViewModel] = []
    private var spaceObserver: NSObjectProtocol?

    init() {
        // On every desktop (Space) switch, make sure the window is on all of them: then it
        // is always on the desktop the user is on, whatever reset it.
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, !self.models.isEmpty else { return }
            Self.keepOnEveryDesktop()
        }
    }

    /// Puts every picture-in-picture window on all desktops (Spaces) and over full-screen
    /// apps, as in Chrome: Chromium asks for that, but not for a CEF browser.
    static func keepOnEveryDesktop() {
        for window in NSApp.windows where isPictureInPictureWindow(window) {
            var behavior = window.collectionBehavior
            behavior.remove([.moveToActiveSpace, .stationary])
            behavior.formUnion([.canJoinAllSpaces, .fullScreenAuxiliary])
            if window.collectionBehavior != behavior {
                window.collectionBehavior = behavior
                window.orderFrontRegardless()
            }
        }
    }

    func update(_ model: TabViewModel, inPictureInPicture: Bool) {
        let listed = models.contains { $0 === model }
        if inPictureInPicture { arrangeWindows() }
        if inPictureInPicture, !listed {
            models.append(model)
        } else if !inPictureInPicture, listed {
            models.removeAll { $0 === model }
        }
        if models.isEmpty { placed.removeAll() }
    }

    /// Picture-in-picture windows already put in their corner: each is placed once when it
    /// opens, then stays where the user drags it.
    private var placed: Set<ObjectIdentifier> = []
    static let cornerInset: CGFloat = 16

    /// The screen the user works on: the one under the pointer.
    static var currentScreen: NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
    }

    /// The top-right corner of `screen`'s visible area (below the menu bar), inset.
    static func topRightFrame(size: NSSize, on screen: NSScreen) -> NSRect {
        let area = screen.visibleFrame
        return NSRect(x: area.maxX - size.width - cornerInset, y: area.maxY - size.height - cornerInset,
                      width: size.width, height: size.height)
    }

    /// Chromium's picture-in-picture window: a frameless widget window floating above the
    /// others (no other window of the app is both).
    static func isPictureInPictureWindow(_ window: NSWindow) -> Bool {
        window.isVisible && window.level >= .floating && !(window.windowController is BrowserWindowController)
            && String(describing: type(of: window)).contains("Frameless")
    }

    /// The picture-in-picture window goes with the user: on every desktop (Space) and over
    /// full-screen apps (keepOnEveryDesktop), and it opens in the top-right corner of the
    /// screen the user works on. The window may appear a moment after the page reports it:
    /// look again shortly.
    private func arrangeWindows() {
        for delay in [0.0, 0.1, 0.3, 0.8] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                Self.keepOnEveryDesktop()
                for window in NSApp.windows where Self.isPictureInPictureWindow(window) {
                    if self.placed.insert(ObjectIdentifier(window)).inserted, let screen = Self.currentScreen {
                        window.setFrame(Self.topRightFrame(size: window.frame.size, on: screen), display: true)
                    }
                }
            }
        }
    }
}

/// The sidebar's bottom section, above the memory line: one row per tab of this window
/// whose video plays in picture-in-picture, stacked. A click goes back to the tab (the video
/// comes back into the page); the close button closes the picture-in-picture window and
/// pauses the video. Empty, it takes no room.
struct PictureInPictureStack: View {
    @ObservedObject var session: WindowSession
    @ObservedObject var tracker: PictureInPictureTracker = .shared
    let onShow: (_ profileID: String, _ tabID: String) -> Void

    var body: some View {
        let rows = tracker.models.compactMap { model -> (TabViewModel, String)? in
            guard let state = session.states.values.first(where: { $0.model(model.id) === model }) else { return nil }
            return (model, state.profileRecord.id)
        }
        VStack(spacing: 2) {
            ForEach(rows, id: \.0.id) { model, profileID in
                PictureInPictureRow(model: model,
                                    onShow: { onShow(profileID, model.id) },
                                    onClose: { model.tab?.closePictureInPicture() })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, rows.isEmpty ? 0 : 4)
        .animation(.easeOut(duration: 0.2), value: rows.map(\.0.id))
    }
}

struct PictureInPictureRow: View {
    @ObservedObject var model: TabViewModel
    let onShow: () -> Void
    let onClose: () -> Void
    @Environment(\.themePalette) private var palette
    @State private var hovering = false
    @State private var hoveringClose = false

    var body: some View {
        // Two buttons side by side, not one inside the other: a click on the close button
        // must never also count as a click on the row.
        HStack(spacing: 4) {
            Button(action: onShow) {
                HStack(spacing: 8) {
                    TabIcon(model: model)
                        .frame(width: 16, height: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(AutoPictureInPicture.videoTitle(model.displayTitle))
                            .font(Theme.ui(12, .medium))
                            .foregroundColor(palette.primaryText.color)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        HStack(spacing: 4) {
                            Image(systemName: "pip")
                                .font(.system(size: 9, weight: .medium))
                            Text("Picture in Picture")
                                .font(Theme.ui(10.5))
                        }
                        .foregroundColor(palette.tertiaryText.color)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Back to the tab")
            .accessibilityLabel("\(AutoPictureInPicture.videoTitle(model.displayTitle)), Picture in Picture")
            .accessibilityHint("Goes back to the tab")

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(hoveringClose ? palette.hover.color : .clear))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundColor(hoveringClose ? palette.primaryText.color : palette.secondaryText.color)
            .onHover { hoveringClose = $0 }
            .help("Close Picture in Picture")
            .accessibilityLabel("Close Picture in Picture")
            .pointingHandCursor()
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovering ? palette.hover.color : palette.hairline.color.opacity(0.5))
        )
        .onHover { hovering = $0 }
    }
}
