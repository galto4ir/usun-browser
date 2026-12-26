import AppKit
import Combine
import UsunCore

/// Find in Page (⌘F) of one tab: what is searched, and what Chromium found. It belongs to
/// the tab, so each pane of a split has its own and it moves with the tab to another window.
final class FindSession: ObservableObject {
    @Published private(set) var isOpen = false
    /// Matches so far, and the highlighted one (from 1; 0: none). nil: not searched yet.
    @Published private(set) var found: (active: Int, count: Int)?
    /// Bumped to put the keyboard in the field.
    @Published private(set) var focusRequest = 0
    private(set) var query = ""
    private let tab: () -> UBTab?

    init(tab: @escaping () -> UBTab?) {
        self.tab = tab
    }

    /// ⌘F: shows the bar, or selects its text again. The last search comes back.
    func open() {
        guard tab() != nil else { return }
        if !isOpen {
            isOpen = true
            search(query)
        }
        focusRequest += 1
    }

    /// Searches from the top while the user types; an empty text clears the highlights.
    func type(_ text: String) {
        guard isOpen, text != query else { return }
        query = text
        search(text)
    }

    /// Return, ⌘G and the arrows: the next match, or the previous one; it wraps around.
    func step(forward: Bool) {
        guard !query.isEmpty, let tab = tab() else { return }
        guard isOpen else {
            isOpen = true
            return search(query)
        }
        tab.findText(query, forward: forward)
    }

    /// The bar goes, and the highlights with it.
    func close() {
        guard isOpen else { return }
        isOpen = false
        found = nil
        tab()?.stopFinding()
    }

    func result(active: Int, count: Int, isFinal: Bool) {
        guard isOpen, !query.isEmpty else { return }  // a late answer
        // Until the search ends, Chromium may not know the highlighted one yet.
        let shown = active > 0 || isFinal ? active : found?.active ?? 0
        found = (min(shown, count), count)
    }

    private func search(_ text: String) {
        if text.isEmpty {
            found = nil
            tab()?.stopFinding()
        } else {
            tab()?.findText(text, forward: true)
        }
    }
}

/// The find bar at a page's top right: the text, "3 of 12", previous, next and close.
final class FindBarView: NSView, NSTextFieldDelegate {
    static let size = NSSize(width: 340, height: 38)

    let field = NSTextField()
    let status = NSTextField(labelWithString: "")
    private(set) var previous = NSButton()
    private(set) var next = NSButton()
    private(set) var closeButton = NSButton()
    private weak var session: FindSession?
    private var sinks: [AnyCancellable] = []
    /// The bar closed while it had the keyboard: the page takes it.
    var onReturnFocus: (() -> Void)?

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        isHidden = true
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.backgroundColor = NSColor(hex: 0x0B1230).cgColor
        layer?.borderColor = Theme.nsBorder.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 10
        shadow = NSShadow()
        layer?.shadowOpacity = 0.35
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -3)

        field.placeholderString = "Find in page"
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.textColor = .white
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = self
        field.setAccessibilityLabel("Find in page")
        status.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        status.alignment = .right
        previous = button("chevron.up", "Previous (⇧⌘G)", #selector(goPrevious))
        next = button("chevron.down", "Next (⌘G)", #selector(goNext))
        closeButton = button("xmark", "Close (Esc)", #selector(closeBar))

        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status.setContentHuggingPriority(.required, for: .horizontal)
        let row = NSStackView(views: [field, status, previous, next, closeButton])
        row.orientation = .horizontal
        row.spacing = 2
        row.setCustomSpacing(8, after: field)
        row.setCustomSpacing(6, after: status)
        row.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 7)
        row.distribution = .fill
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// A click on the bar's edge is not one on the page under it, nor does it move the window.
    override func mouseDown(with event: NSEvent) {}
    override var mouseDownCanMoveWindow: Bool { false }

    private func button(_ symbol: String, _ help: String, _ action: Selector) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: help) ?? NSImage(),
                              target: self, action: action)
        button.isBordered = false
        button.refusesFirstResponder = true
        button.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        button.contentTintColor = NSColor(hex: 0xA1A9BC)
        button.toolTip = help
        button.widthAnchor.constraint(equalToConstant: 24).isActive = true
        button.heightAnchor.constraint(equalToConstant: 24).isActive = true
        return button
    }

    /// Follows `session` (nil: none, hidden).
    func bind(_ session: FindSession?) {
        guard session !== self.session || sinks.isEmpty else { return }
        self.session = session
        sinks = []
        isHidden = true
        guard let session else { return }
        sinks.append(session.$isOpen.sink { [weak self] open in self?.show(open) })
        sinks.append(session.$found.sink { [weak self] found in self?.show(found) })
        sinks.append(session.$focusRequest.dropFirst().sink { [weak self] _ in
            guard let self else { return }
            self.window?.makeFirstResponder(self.field)
            self.field.currentEditor()?.selectAll(nil)
        })
    }

    private func show(_ open: Bool) {
        guard open == isHidden else { return }
        if open {
            field.stringValue = session?.query ?? ""
            isHidden = false
            superview?.needsLayout = true
        } else {
            let hadFocus = field.currentEditor() != nil
            isHidden = true
            if hadFocus { onReturnFocus?() }
        }
    }

    private func show(_ found: (active: Int, count: Int)?) {
        status.stringValue = found.map { $0.count == 0 ? "No results" : "\($0.active) of \($0.count)" } ?? ""
        status.textColor = found?.count == 0 ? NSColor(hex: 0xFF6B6B) : NSColor(hex: 0xA1A9BC)
        let hasMatches = (found?.count ?? 0) > 0
        previous.isEnabled = hasMatches
        next.isEnabled = hasMatches
    }

    @objc private func goPrevious() { session?.step(forward: false) }
    @objc private func goNext() { session?.step(forward: true) }
    @objc private func closeBar() { session?.close() }

    func controlTextDidChange(_ notification: Notification) { session?.type(field.stringValue) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            session?.step(forward: NSApp.currentEvent?.modifierFlags.contains(.shift) != true)
        case #selector(NSResponder.moveUp(_:)): session?.step(forward: false)
        case #selector(NSResponder.moveDown(_:)): session?.step(forward: true)
        case #selector(NSResponder.cancelOperation(_:)): session?.close()
        default: return false
        }
        return true
    }
}
