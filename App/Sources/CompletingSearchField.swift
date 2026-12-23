import AppKit
import SwiftUI
import UsunCore

/// What the field shows after the typed text: the rest of the selected result ("truments",
/// selected, so typing on replaces it) and what Return does ("— Open").
struct SearchCompletion: Equatable {
    var suffix = ""
    var hint = ""
}

/// The text and results behind a `CompletingSearchField`.
protocol SearchFieldModel: ObservableObject {
    /// What the user typed, without the completion.
    var query: String { get }
    var completion: SearchCompletion { get }
    /// The user changed the text; `completes`: by typing a character at its end.
    func type(_ text: String, completes: Bool)
    func moveSelection(by offset: Int)
    func chooseSelected()
    func cancel()
}

/// A search field that fills in the selected result as you type, as Spotlight does: the
/// filled-in part and the hint are marked together. Return takes it, → or Tab keeps the
/// text to go on typing, Delete takes the filled-in part away.
struct CompletingSearchField<Model: SearchFieldModel>: NSViewRepresentable {
    @ObservedObject var model: Model
    let placeholder: String
    let fontSize: CGFloat
    /// The keyboard goes to the field each time this grows (from 1).
    var focusRequest: Int
    var onFocusChange: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> CompletingFieldView {
        let view = CompletingFieldView(placeholder: placeholder, fontSize: fontSize)
        view.field.delegate = context.coordinator
        context.coordinator.view = view
        return view
    }

    func updateNSView(_ view: CompletingFieldView, context: Context) {
        context.coordinator.model = model
        view.onFocusChange = onFocusChange
        view.show(model.query, model.completion)
        if focusRequest != context.coordinator.focusRequest {
            context.coordinator.focusRequest = focusRequest
            // Next turn: the view may not be in its window yet, or the window not key.
            DispatchQueue.main.async { [weak view] in view?.focus() }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: CompletingFieldView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 200, height: nsView.lineHeight)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var model: Model
        weak var view: CompletingFieldView?
        var focusRequest = 0
        /// The change being made is a deletion: what it leaves is not filled in again.
        private var isDeleting = false

        init(model: Model) { self.model = model }

        func controlTextDidChange(_ notification: Notification) {
            guard let view, !view.isApplying else { return }
            let text = view.field.stringValue
            let editor = view.field.currentEditor() as? NSTextView
            let atEnd = editor.map { $0.selectedRange() == NSRange(location: ($0.string as NSString).length, length: 0) } ?? false
            // One more character than was typed, or than was shown (a kept completion).
            let grewByOne = text.count == model.query.count + 1 || text.count == view.shownText.count + 1
            let completes = !isDeleting && atEnd && grewByOne && editor?.hasMarkedText() == false
            isDeleting = false
            model.type(text, completes: completes)
            view.show(model.query, model.completion)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            isDeleting = false
            switch selector {
            case #selector(NSResponder.moveUp(_:)): model.moveSelection(by: -1)
            case #selector(NSResponder.moveDown(_:)): model.moveSelection(by: 1)
            case #selector(NSResponder.insertNewline(_:)): model.chooseSelected()
            case #selector(NSResponder.cancelOperation(_:)): model.cancel()
            case #selector(NSResponder.insertTab(_:)):
                // Keeps what was filled in; with nothing to keep, Tab stays in the field.
                textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
            default:
                isDeleting = NSStringFromSelector(selector).hasPrefix("delete")
                return false
            }
            view?.show(model.query, model.completion)
            return true
        }
    }
}

/// The text field, the mark behind the filled-in part and the hint after the text.
final class CompletingFieldView: NSView {
    let field: NSTextField
    private let hint = NSTextField(labelWithString: "")
    private let mark = NSView()
    private let font: NSFont
    var onFocusChange: ((Bool) -> Void)?
    /// True while the view itself changes the text (nothing was typed).
    private(set) var isApplying = false
    /// The text and completion shown last.
    private(set) var shownText = ""
    private var typed = ""
    private var completion = SearchCompletion()
    private var observer: NSObjectProtocol?

    /// How far a text field draws its text from its edge.
    private static let textInset: CGFloat = 2
    private static let hintGap: CGFloat = 4

    init(placeholder: String, fontSize: CGFloat) {
        font = .systemFont(ofSize: fontSize)
        let field = FocusReportingField()
        self.field = field
        super.init(frame: .zero)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = font
        field.textColor = NSColor(Theme.foreground)
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder, attributes: [.font: font, .foregroundColor: NSColor(Theme.muted)])
        field.setAccessibilityLabel(placeholder)
        field.onFocus = { [weak self] in self?.focusChanged(true) }
        hint.font = font
        hint.textColor = NSColor(Theme.muted)
        hint.lineBreakMode = .byTruncatingTail
        mark.wantsLayer = true
        mark.layer?.cornerRadius = 6
        mark.layer?.cornerCurve = .continuous
        mark.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        for view in [mark, hint, field] as [NSView] { addSubview(view) }
        mark.isHidden = true
        hint.isHidden = true
        NotificationCenter.default.addObserver(self, selector: #selector(editingEnded),
                                               name: NSControl.textDidEndEditingNotification, object: field)
        // The user may click into the filled-in part or keep it (→): the mark goes.
        observer = NotificationCenter.default.addObserver(
            forName: NSTextView.didChangeSelectionNotification, object: nil, queue: nil) { [weak self] note in
            guard let self, !self.isApplying, let editor = note.object as? NSTextView,
                  editor === self.field.currentEditor() else { return }
            self.placeHint()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// The height the text itself needs, so it is centred in the field.
    var lineHeight: CGFloat { ceil(field.intrinsicContentSize.height) }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: lineHeight) }

    override func layout() {
        super.layout()
        field.frame = NSRect(x: 0, y: ((bounds.height - lineHeight) / 2).rounded(), width: bounds.width, height: lineHeight)
        placeHint()
    }

    func focus() {
        guard let window, field.currentEditor() == nil else { return }
        window.makeFirstResponder(field)
    }

    private func focusChanged(_ focused: Bool) {
        if focused, let editor = field.currentEditor() as? NSTextView {
            // An address is never corrected.
            editor.isAutomaticSpellingCorrectionEnabled = false
            editor.isAutomaticTextReplacementEnabled = false
            editor.isAutomaticQuoteSubstitutionEnabled = false
            editor.isAutomaticDashSubstitutionEnabled = false
            editor.isContinuousSpellCheckingEnabled = false
            editor.insertionPointColor = NSColor(Theme.astralBlue)
        }
        // Not while SwiftUI may be updating.
        DispatchQueue.main.async { [weak self] in self?.onFocusChange?(focused) }
    }

    @objc private func editingEnded(_ note: Notification) {
        placeHint()
        focusChanged(false)
    }

    /// Shows the typed text with its completion selected after it. The cursor is left alone
    /// when the field shows that text already.
    func show(_ typed: String, _ completion: SearchCompletion) {
        let text = typed + completion.suffix
        guard text != shownText || completion != self.completion || typed != self.typed || field.stringValue != text
        else { return }
        self.typed = typed
        self.completion = completion
        shownText = text
        guard let editor = field.currentEditor() as? NSTextView else {
            if field.stringValue != text { field.stringValue = text }
            placeHint()
            return
        }
        guard !editor.hasMarkedText() else { placeHint(); return }  // still composing a character
        isApplying = true
        if editor.string != text {
            // Only the end that differs, so ⌘Z and the typed part's cursor stay right.
            let same = (editor.string as NSString).commonPrefix(with: text, options: .literal) as NSString
            let range = NSRange(location: same.length, length: (editor.string as NSString).length - same.length)
            editor.insertText((text as NSString).substring(from: same.length), replacementRange: range)
        }
        if !completion.suffix.isEmpty {
            editor.setSelectedRange(NSRange(location: (typed as NSString).length, length: (completion.suffix as NSString).length))
        }
        isApplying = false
        placeHint()
    }

    /// The hint after the text, and the mark behind the filled-in part and the hint.
    private func placeHint() {
        let editor = field.currentEditor() as? NSTextView
        let start = Self.textInset + width(typed)
        let end = Self.textInset + width(shownText)
        hint.stringValue = completion.hint
        let hintWidth = width(completion.hint) + 3 * Self.textInset
        // A text longer than the field scrolls: there is no room for a hint, and the
        // filled-in part is selected the usual way.
        let fits = end + 8 < bounds.width
        let showsHint = editor != nil && !completion.hint.isEmpty && fits && field.stringValue == shownText
        let isSelected = editor?.selectedRange() == NSRange(
            location: (typed as NSString).length, length: (completion.suffix as NSString).length)
        let isMarked = showsHint && isSelected && !completion.suffix.isEmpty
        let hintEnd = min(end + Self.hintGap + hintWidth, bounds.width)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hint.isHidden = !showsHint
        mark.isHidden = !isMarked
        // The same font and frame as the field: the same baseline.
        hint.frame = NSRect(x: end + Self.hintGap, y: field.frame.minY,
                            width: max(hintEnd - end - Self.hintGap, 0), height: field.frame.height)
        mark.frame = NSRect(x: start, y: field.frame.minY - 3, width: max(min(hintEnd + 6, bounds.width) - start, 0),
                            height: field.frame.height + 6)
        CATransaction.commit()
        editor?.selectedTextAttributes = isMarked
            ? [.backgroundColor: NSColor.clear]
            : [.backgroundColor: NSColor.selectedTextBackgroundColor]
    }

    private func width(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }
}

/// Says when it gets the keyboard.
private final class FocusReportingField: NSTextField {
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocus?() }
        return became
    }
}
