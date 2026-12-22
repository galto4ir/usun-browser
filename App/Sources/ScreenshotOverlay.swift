import AppKit
import SwiftUI

/// The frozen page while a screenshot is taken: its picture, dimmed but for the area being
/// dragged, with a bar of the other choices. It lies exactly over the page.
final class ScreenshotOverlay: NSView {
    let image: CGImage
    /// An area was dragged, in this view's coordinates (top-left origin).
    var onArea: ((CGRect) -> Void)?
    var onVisible: (() -> Void)?
    var onFull: (() -> Void)?
    var onCancel: (() -> Void)?

    /// The full page is being captured: only cancelling is left.
    var isWorking = false {
        didSet {
            dragStart = nil
            selection = nil
            updateBar()
            window?.invalidateCursorRects(for: self)
        }
    }

    /// Smaller drags are slips of a click.
    private static let smallestSide: CGFloat = 4

    private let picture = CALayer()
    private let shade = CAShapeLayer()
    private let outline = CAShapeLayer()
    private let sizeLabel = NSTextField(labelWithString: "")
    private let bar: NSHostingView<ScreenshotBar>
    private var dragStart: NSPoint?
    private var selection: CGRect? { didSet { drawSelection() } }

    init(image: CGImage, page: NSView) {
        self.image = image
        bar = NSHostingView(rootView: ScreenshotBar(isWorking: false, visible: {}, full: {}, cancel: {}))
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
        for part in [picture, shade, outline] { layer?.addSublayer(part) }

        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        sizeLabel.textColor = .white
        sizeLabel.wantsLayer = true
        sizeLabel.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.75).cgColor
        sizeLabel.layer?.cornerRadius = 4
        sizeLabel.isHidden = true
        addSubview(sizeLabel)

        bar.appearance = NSAppearance(named: .darkAqua)
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)
        NSLayoutConstraint.activate([
            bar.centerXAnchor.constraint(equalTo: centerXAnchor),
            bar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20),
        ])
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
        bar.rootView = ScreenshotBar(isWorking: isWorking, visible: { [weak self] in self?.onVisible?() },
                                     full: { [weak self] in self?.onFull?() }, cancel: { [weak self] in self?.onCancel?() })
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func layout() {
        super.layout()
        drawSelection()
    }

    @objc private func pageResized(_ notification: Notification) { onCancel?() }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: isWorking ? .arrow : .crosshair)
        addCursorRect(bar.frame, cursor: .arrow)
    }

    private func drawSelection() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for part in [picture, shade, outline] { part.frame = bounds }
        let path = CGMutablePath()
        path.addRect(bounds)
        if let selection { path.addRect(selection) }
        shade.path = path
        outline.path = selection.map { CGPath(rect: $0.insetBy(dx: -0.5, dy: -0.5), transform: nil) }
        bar.isHidden = selection != nil
        sizeLabel.isHidden = selection == nil
        guard let selection else { return }
        sizeLabel.stringValue = " \(Int(selection.width.rounded())) × \(Int(selection.height.rounded())) "
        sizeLabel.sizeToFit()
        // Below the area's right end, or inside it at the bottom of the page.
        let size = sizeLabel.frame.size
        let below = selection.maxY + 6
        sizeLabel.setFrameOrigin(NSPoint(
            x: max(4, min(selection.maxX, bounds.maxX - 4) - size.width),
            y: below + size.height > bounds.maxY ? selection.maxY - size.height - 6 : below))
    }

    // MARK: Mouse and keys

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard !isWorking else { return }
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
        guard dragStart != nil else { return }
        dragStart = nil
        let area = selection
        selection = nil
        guard let area, area.width >= Self.smallestSide, area.height >= Self.smallestSide else { return }
        onArea?(area)
    }

    // The frozen page doesn't scroll, and the live one under it mustn't either.
    override func scrollWheel(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: onCancel?()  // Esc
        case 36, 76: if !isWorking { onVisible?() }  // Return, Enter
        default: break  // not to the page
        }
    }
}

/// The choices under a frozen page.
struct ScreenshotBar: View {
    let isWorking: Bool
    let visible: () -> Void
    let full: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            if isWorking {
                ProgressView().controlSize(.small).padding(.leading, 10)
                Text("Capturing the full page…").foregroundStyle(Theme.muted).padding(.horizontal, 6)
            } else {
                Text("Drag to select an area").foregroundStyle(Theme.muted).padding(.horizontal, 10)
                BarButton(title: "Visible Page", symbol: "macwindow", help: "Capture what you see (Return)", action: visible)
                BarButton(title: "Full Page", symbol: "doc.text", help: "Capture the whole page, top to bottom", action: full)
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
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                Label(title, systemImage: symbol)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(hovering ? 0.16 : 0.08)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(help).onHover { hovering = $0 }
        }
    }
}
