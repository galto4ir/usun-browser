import AppKit
import SwiftUI

/// The frozen page while a screenshot is taken: its picture, dimmed but for the drawn area,
/// with a bar of what can be done. The area stays until Copy, Save or another drag. It lies
/// exactly over the page.
final class ScreenshotOverlay: NSView {
    let image: CGImage
    var onUse: ((ScreenshotController.Use) -> Void)?
    var onFull: (() -> Void)?
    var onCancel: (() -> Void)?

    enum Phase {
        case drawing
        /// The full page is being captured: only cancelling is left.
        case working
        /// The full page, waiting for Copy or Save.
        case fullPage(preview: CGImage, isCut: Bool)
    }

    var phase = Phase.drawing {
        didSet {
            dragStart = nil
            selection = nil
            if case .fullPage(let image, _) = phase { preview.contents = image }
            updateBar()
            window?.invalidateCursorRects(for: self)
        }
    }

    private var isDrawing: Bool {
        if case .drawing = phase { return true }
        return false
    }

    /// Where the full page's preview fits: above the bar.
    var previewRoom: CGSize {
        CGSize(width: max(bounds.width - 48, 1), height: max(bounds.height - 24 - Self.barRoom, 1))
    }

    private static let barRoom: CGFloat = 80

    /// Smaller drags are slips of a click.
    private static let smallestSide: CGFloat = 4

    private let picture = CALayer()
    private let shade = CAShapeLayer()
    private let outline = CAShapeLayer()
    private let preview = CALayer()
    private let sizeLabel = NSTextField(labelWithString: "")
    private let bar: NSHostingView<ScreenshotBar>
    private var dragStart: NSPoint?
    /// The drawn area, in this view's coordinates (top-left origin).
    private(set) var selection: CGRect? { didSet { drawSelection() } }

    init(image: CGImage, page: NSView) {
        self.image = image
        bar = NSHostingView(rootView: ScreenshotBar())
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        picture.contents = image
        picture.contentsGravity = .resize
        shade.fillColor = NSColor.black.withAlphaComponent(0.4).cgColor
        shade.fillRule = .evenOdd
        outline.fillColor = nil
        outline.strokeColor = NSColor.white.cgColor
        outline.lineWidth = 1
        preview.contentsGravity = .resize
        // Seen on any page: a dark one's picture would melt into a dark backdrop.
        preview.borderWidth = 2
        preview.borderColor = NSColor(Theme.astralBlue).cgColor
        preview.isHidden = true
        preview.shadowOpacity = 0.5
        preview.shadowRadius = 16
        preview.shadowOffset = .zero
        for part in [picture, shade, outline, preview] { layer?.addSublayer(part) }

        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        sizeLabel.textColor = .white
        sizeLabel.wantsLayer = true
        sizeLabel.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.75).cgColor
        sizeLabel.layer?.cornerRadius = 4
        sizeLabel.isHidden = true
        addSubview(sizeLabel)

        bar.appearance = NSAppearance(named: .darkAqua)
        addSubview(bar)
        updateBar()
        // The window, sidebar or split was resized: the picture no longer matches the page.
        page.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(pageResized),
                                               name: NSView.frameDidChangeNotification, object: page)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Capture page")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func updateBar() {
        let content: ScreenshotBar.Content = switch phase {
        case .drawing: selection == nil ? .choose : .use(note: nil)
        case .working: .working
        case .fullPage(_, let isCut): .use(note: isCut ? "The page is too long: its end is cut off." : nil)
        }
        bar.rootView = ScreenshotBar(content: content, visible: { [weak self] in self?.selectAll(nil) },
                                     full: { [weak self] in self?.onFull?() }, use: { [weak self] in self?.onUse?($0) },
                                     cancel: { [weak self] in self?.onCancel?() })
        placeBar()
    }

    /// Under the drawn area, or inside it when there is no room below; else at the bottom.
    private func placeBar() {
        let size = bar.fittingSize
        var origin = NSPoint(x: bounds.midX - size.width / 2, y: bounds.maxY - 20 - size.height)
        if let selection {
            origin.x = max(8, min(selection.maxX - size.width, bounds.maxX - 8 - size.width))
            let below = selection.maxY + 10
            origin.y = below + size.height <= bounds.maxY - 8 ? below : max(8, min(selection.maxY, bounds.maxY) - size.height - 10)
        }
        bar.frame = NSRect(origin: origin, size: size)
        window?.invalidateCursorRects(for: self)
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func layout() {
        super.layout()
        drawSelection()
        placeBar()
    }

    @objc private func pageResized(_ notification: Notification) { onCancel?() }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: isDrawing ? .crosshair : .arrow)
        addCursorRect(bar.frame, cursor: .arrow)
    }

    private func drawSelection() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for part in [picture, shade, outline] { part.frame = bounds }
        if case .fullPage(let image, _) = phase {
            // As large as fits, centred; the border goes around the picture, not over it.
            let room = previewRoom
            let scale = min(room.width / CGFloat(image.width), room.height / CGFloat(image.height))
            let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            preview.frame = CGRect(x: 24 + (room.width - size.width) / 2, y: 24 + (room.height - size.height) / 2,
                                   width: size.width, height: size.height).integral.insetBy(dx: -2, dy: -2)
            preview.isHidden = false
            // The page behind only just shows, or it reads as part of the picture.
            shade.fillColor = NSColor(Theme.panel).withAlphaComponent(0.94).cgColor
        } else {
            preview.isHidden = true
            shade.fillColor = NSColor.black.withAlphaComponent(isDrawing ? 0.4 : 0.65).cgColor
        }
        let path = CGMutablePath()
        path.addRect(bounds)
        if let selection { path.addRect(selection) }
        shade.path = path
        outline.path = selection.map { CGPath(rect: $0.insetBy(dx: -0.5, dy: -0.5), transform: nil) }
        bar.isHidden = dragStart != nil && selection != nil
        sizeLabel.isHidden = selection == nil
        guard let selection else { return }
        sizeLabel.stringValue = " \(Int(selection.width.rounded())) × \(Int(selection.height.rounded())) "
        sizeLabel.sizeToFit()
        // Above the area's left end, or inside it at the top of the page; the bar goes below.
        let size = sizeLabel.frame.size
        let above = selection.minY - size.height - 6
        sizeLabel.setFrameOrigin(NSPoint(x: max(4, min(selection.minX, bounds.maxX - 4 - size.width)),
                                         y: above < 4 ? selection.minY + 6 : above))
    }

    // MARK: Mouse and keys

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard isDrawing else { return }
        dragStart = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart else { return }
        let point = convert(event.locationInWindow, from: nil)
        selection = CGRect(x: min(dragStart.x, point.x), y: min(dragStart.y, point.y),
                           width: abs(point.x - dragStart.x), height: abs(point.y - dragStart.y))
            .intersection(bounds)
    }

    override func mouseUp(with event: NSEvent) {
        guard let dragStart else { return }
        self.dragStart = nil
        let end = convert(event.locationInWindow, from: nil)
        // A click clears the area drawn before.
        if abs(end.x - dragStart.x) < Self.smallestSide || abs(end.y - dragStart.y) < Self.smallestSide { selection = nil }
        drawSelection()
        updateBar()
    }

    // MARK: Edit menu

    /// ⌘A, Visible Page: all that shows.
    override func selectAll(_ sender: Any?) {
        guard isDrawing else { return }
        dragStart = nil
        selection = bounds
        updateBar()
    }

    /// ⌘C
    @objc func copy(_ sender: Any?) { if canUse { onUse?(.copy) } }

    private var canUse: Bool {
        switch phase {
        case .drawing: selection != nil && dragStart == nil
        case .working: false
        case .fullPage: true
        }
    }

    // The frozen page doesn't scroll, and the live one under it mustn't either.
    override func scrollWheel(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: onCancel?()  // Esc
        case 36, 76: if canUse { onUse?(.copy) } else { selectAll(nil) }  // Return, Enter
        default: break  // not to the page
        }
    }
}

/// The choices on a frozen page.
struct ScreenshotBar: View {
    enum Content: Equatable {
        case choose, working
        case use(note: String?)
    }

    var content = Content.choose
    var visible: () -> Void = {}
    var full: () -> Void = {}
    var use: (ScreenshotController.Use) -> Void = { _ in }
    var cancel: () -> Void = {}

    var body: some View {
        HStack(spacing: 6) {
            switch content {
            case .choose:
                Text("Drag to select an area").foregroundStyle(Theme.muted).padding(.horizontal, 10)
                BarButton(title: "Visible Page", symbol: "macwindow", help: "Select what you see (Return)", action: visible)
                BarButton(title: "Full Page", symbol: "doc.text.viewfinder", help: "Capture the whole page, top to bottom", action: full)
            case .working:
                ProgressView().controlSize(.small).padding(.leading, 10)
                Text("Capturing the full page…").foregroundStyle(Theme.muted).padding(.horizontal, 6)
            case .use(let note):
                if let note { Text(note).foregroundStyle(Theme.muted).padding(.horizontal, 10) }
                BarButton(title: "Copy", symbol: "doc.on.doc", help: "Copy the picture (⌘C or Return)", prominent: true) { use(.copy) }
                BarButton(title: "Save", symbol: "arrow.down.to.line", help: "Save the picture to Downloads") { use(.save) }
            }
            CloseGlyph(help: "Cancel (Esc)", action: cancel).accessibilityLabel("Cancel")
        }
        .font(Theme.ui(13, .medium))
        .foregroundStyle(Theme.foreground)
        .lineLimit(1)
        .fixedSize()
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.12)))
    }

    private struct BarButton: View {
        let title: String
        let symbol: String
        let help: String
        var prominent = false
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                Label(title, systemImage: symbol)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(prominent ? AnyShapeStyle(Theme.signature) : AnyShapeStyle(.white.opacity(hovering ? 0.16 : 0.08)))
                        .brightness(prominent && hovering ? 0.08 : 0))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(help).onHover { hovering = $0 }
        }
    }
}
