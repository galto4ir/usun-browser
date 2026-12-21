import AppKit
import Combine
import UsunCore

/// Where DevTools open: one choice for the whole app (every profile and window), kept in
/// the settings table (`devTools.*` keys). How big docked DevTools are is DevTools' own
/// setting (its splitter), kept with its other settings in the profile.
final class DevToolsSettings: ObservableObject {
    static let shared = DevToolsSettings()

    @Published private(set) var layout = DevToolsLayout()
    private var store: BrowserStore?

    /// Reads the saved layout (once the store is open).
    func load(from store: BrowserStore) {
        self.store = store
        layout = DevToolsLayout(settings: { key in (try? store.setting(key)) ?? nil })
        UBTab.defaultDevToolsDock = layout.dock.engineDock
    }

    /// Opens DevTools at `dock` from now on (a menu choice or DevTools' own Dock side).
    func choose(_ dock: DevToolsDock) {
        layout.choose(dock)
        UBTab.defaultDevToolsDock = dock.engineDock
        save()
    }

    private func save() {
        guard let store else { return }
        do {
            for (key, value) in layout.settings {
                try store.setSetting(key, to: value)
            }
        } catch {
            NSLog("Usun: could not save the DevTools layout: \(error)")
        }
    }
}

extension DevToolsDock {
    init(_ dock: UBDevToolsDock) {
        switch dock {
        case .right: self = .right
        case .bottom: self = .bottom
        case .left: self = .left
        case .undocked: self = .undocked
        @unknown default: self = .right
        }
    }

    var engineDock: UBDevToolsDock {
        switch self {
        case .right: .right
        case .bottom: .bottom
        case .left: .left
        case .undocked: .undocked
        }
    }
}

/// A tab's page with its docked DevTools. Docked DevTools cover the whole area, as in
/// Chrome: they draw their panels on the dock side and leave the rest empty, and the page
/// lies above them exactly there (`inspectedPageBounds`). DevTools' own splitter resizes
/// them. Without docked DevTools the page fills the area.
final class TabContentView: NSView {
    private(set) weak var page: NSView?
    private(set) weak var devTools: NSView?
    /// Where DevTools left room for the page, in their view with a top-left origin; empty
    /// until they have said so.
    private var inspectedPageBounds = NSRect.zero

    /// Shows `page` and, if DevTools are docked, `devTools` under it. Views it showed
    /// before leave it (only if they are still its own: an undocked DevTools view lives in
    /// a window of its own by now).
    func show(page: NSView?, devTools: NSView?, inspectedPageBounds: NSRect) {
        for old in [self.page, self.devTools] {
            if let old, old !== page, old !== devTools, old.superview === self {
                old.removeFromSuperview()
            }
        }
        self.page = page
        self.devTools = devTools
        self.inspectedPageBounds = inspectedPageBounds
        for view in [devTools, page].compactMap({ $0 }) where view.superview !== self {
            view.removeFromSuperview()
            view.autoresizingMask = []
            // DevTools go under the page, also when they open after it is shown.
            addSubview(view, positioned: view === devTools ? .below : .above, relativeTo: nil)
        }
        layoutContent()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        layoutContent()
    }

    private func layoutContent() {
        devTools?.frame = bounds
        page?.frame = pageFrame
    }

    /// The page's place: the room DevTools left for it (converted to this view's
    /// bottom-left origin and kept inside it), or the whole area when there are no docked
    /// DevTools or they have not said yet (they are under the page, so nothing shows).
    private var pageFrame: NSRect {
        guard devTools != nil, !inspectedPageBounds.isEmpty else { return bounds }
        let room = NSRect(x: bounds.minX + inspectedPageBounds.minX,
                          y: bounds.maxY - inspectedPageBounds.maxY,
                          width: inspectedPageBounds.width, height: inspectedPageBounds.height)
        let frame = room.intersection(bounds)
        return frame.isEmpty ? bounds : frame
    }
}
