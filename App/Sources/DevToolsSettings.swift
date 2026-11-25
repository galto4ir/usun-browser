import AppKit
import UsunCore

/// Where DevTools open and how big docked DevTools are: one choice for the whole app
/// (every profile and window), kept in the settings table (`devTools.*` keys).
final class DevToolsSettings {
    static let shared = DevToolsSettings()

    private(set) var layout = DevToolsLayout()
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

    /// The user dragged the divider of DevTools docked on `side`. While dragging, only
    /// the layout follows (`save` false); the store is written on release.
    func setSize(_ size: Double, for side: DevToolsDock, save: Bool = true) {
        guard side.isDocked, size > 0 else { return }
        layout.sizes[side] = size
        if save { self.save() }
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

/// A tab's page with its docked DevTools beside or below it, and the divider between
/// them. Without docked DevTools the page fills it.
final class TabContentView: NSView {
    private(set) weak var page: NSView?
    private(set) weak var devTools: NSView?
    private(set) var dock: DevToolsDock = .right
    private let divider = DevToolsDivider()

    override init(frame: NSRect) {
        super.init(frame: frame)
        divider.onDrag = { [weak self] point in self?.dragDivider(to: point) }
        divider.onDragEnded = { [weak self] in self?.saveSize() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// The DevTools' current size (width or height), clamped to the space there is.
    private var devToolsSize: Double {
        let available = dock.isVertical ? bounds.width : bounds.height
        return DevToolsLayout.clamp(DevToolsSettings.shared.layout.size(for: dock), side: dock,
                                    available: available - DevToolsDivider.thickness)
    }

    /// Shows `page` and, if not nil, `devTools` docked on `dock`. Views it showed before
    /// leave it (only if they are still its own: an undocked DevTools view lives in a
    /// window of its own by now).
    func show(page: NSView?, devTools: NSView?, dock: DevToolsDock) {
        for old in [self.page, self.devTools] {
            if let old, old !== page, old !== devTools, old.superview === self {
                old.removeFromSuperview()
            }
        }
        self.page = page
        self.devTools = dock.isDocked ? devTools : nil
        self.dock = dock
        for view in [page, self.devTools].compactMap({ $0 }) where view.superview !== self {
            view.removeFromSuperview()
            view.autoresizingMask = []
            addSubview(view, positioned: .below, relativeTo: divider)
        }
        if self.devTools != nil {
            if divider.superview !== self { addSubview(divider) }
        } else {
            divider.removeFromSuperview()
        }
        layoutContent()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        layoutContent()
    }

    private func layoutContent() {
        guard let page else { return }
        guard let devTools else {
            page.frame = bounds
            return
        }
        let size = CGFloat(devToolsSize)
        let line = DevToolsDivider.thickness
        let grab = DevToolsDivider.grabMargin
        let (width, height) = (bounds.width, bounds.height)
        switch dock {
        case .right:
            page.frame = NSRect(x: 0, y: 0, width: max(0, width - size - line), height: height)
            divider.frame = NSRect(x: page.frame.maxX, y: 0, width: line, height: height).insetBy(dx: -grab, dy: 0)
            devTools.frame = NSRect(x: width - size, y: 0, width: size, height: height)
        case .left:
            devTools.frame = NSRect(x: 0, y: 0, width: size, height: height)
            divider.frame = NSRect(x: size, y: 0, width: line, height: height).insetBy(dx: -grab, dy: 0)
            page.frame = NSRect(x: size + line, y: 0, width: max(0, width - size - line), height: height)
        case .bottom, .undocked:
            devTools.frame = NSRect(x: 0, y: 0, width: width, height: size)
            divider.frame = NSRect(x: 0, y: size, width: width, height: line).insetBy(dx: 0, dy: -grab)
            page.frame = NSRect(x: 0, y: size + line, width: width, height: max(0, height - size - line))
        }
        divider.isVertical = dock.isVertical
    }

    /// `point` is in this view's coordinates.
    private func dragDivider(to point: NSPoint) {
        let requested: Double = switch dock {
        case .right: bounds.width - point.x
        case .left: point.x
        case .bottom, .undocked: point.y
        }
        let available = (dock.isVertical ? bounds.width : bounds.height) - DevToolsDivider.thickness
        pendingSize = DevToolsLayout.clamp(requested, side: dock, available: available)
        DevToolsSettings.shared.setSize(pendingSize ?? requested, for: dock, save: false)
        layoutContent()
    }

    private var pendingSize: Double?

    private func saveSize() {
        guard let pendingSize else { return }
        self.pendingSize = nil
        DevToolsSettings.shared.setSize(pendingSize, for: dock)
    }
}

/// The line between the page and docked DevTools; drag it to resize DevTools. Its frame
/// is a few points wider than the line it draws (over the edges of the page and
/// DevTools), so it is easy to grab.
final class DevToolsDivider: NSView {
    static let thickness: CGFloat = 1
    static let grabMargin: CGFloat = 3

    var isVertical = true {
        didSet { if oldValue != isVertical { window?.invalidateCursorRects(for: self) } }
    }
    var onDrag: ((NSPoint) -> Void)?
    var onDragEnded: (() -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        Theme.nsBorder.setFill()
        let margin = Self.grabMargin
        bounds.insetBy(dx: isVertical ? margin : 0, dy: isVertical ? 0 : margin).fill()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: isVertical ? .resizeLeftRight : .resizeUpDown)
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        guard let superview else { return }
        onDrag?(superview.convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        onDragEnded?()
    }
}
