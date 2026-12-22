import AppKit
import SwiftUI
import UsunCore

/// "Copied" or "Saved to Downloads": a small picture of the screenshot in the window's corner.
/// Click a saved one to open the file, drag it to take the file elsewhere. It leaves after 5
/// seconds, not while the pointer is over it.
final class ScreenshotThumbnail: NSHostingView<ScreenshotThumbnailView> {
    var onClose: (() -> Void)? {
        didSet { rootView.close = { [weak self] in self?.onClose?() } }
    }

    init(shot: ScreenshotController.Shot) {
        super.init(rootView: ScreenshotThumbnailView(preview: Self.preview(of: shot.image), outcome: shot.outcome))
        appearance = NSAppearance(named: .darkAqua)
    }

    @available(*, unavailable)
    required init(rootView: ScreenshotThumbnailView) { fatalError("use init(shot:)") }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private static func preview(of image: CGImage) -> NSImage {
        let size = ScreenshotThumbnailView.previewSize
        // Of a long page, its top.
        let top = CGFloat(image.width) * size.height / size.width
        let shown = image.cropping(to: CGRect(x: 0, y: 0, width: CGFloat(image.width), height: min(CGFloat(image.height), top.rounded(.up)))) ?? image
        let small = Screenshot.preview(of: shown, in: size) ?? shown
        return NSImage(cgImage: small, size: NSSize(width: small.width / 2, height: small.height / 2))
    }
}

struct ScreenshotThumbnailView: View {
    static let previewSize = CGSize(width: 220, height: 130)

    let preview: NSImage
    let outcome: ScreenshotController.Shot.Outcome
    var close: () -> Void = {}
    @State private var hovering = false

    private var file: URL? {
        if case .saved(let file) = outcome { return file }
        return nil
    }

    static func title(_ outcome: ScreenshotController.Shot.Outcome) -> String {
        switch outcome {
        case .copied: "Copied"
        case .saved: "Saved to Downloads"
        case .copiedInstead: "Copied, but not saved"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            picture
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.title(outcome)).font(Theme.ui(12, .medium))
                    if outcome == .copiedInstead { note("Usun couldn't write to Downloads.") }
                }
                Spacer(minLength: 4)
                if let file {
                    Button { DownloadManager.shared.showInFinder(file); close() } label: {
                        Image(systemName: "folder").font(.system(size: 12)).foregroundStyle(Theme.muted)
                            .frame(width: 22, height: 22).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Show in Finder").accessibilityLabel("Show in Finder")
                }
                CloseGlyph(help: "Close", action: close).accessibilityLabel("Close")
            }
            .frame(width: Self.previewSize.width)
        }
        .padding(10)
        .foregroundStyle(Theme.foreground)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .onHover { hovering = $0 }
        // Starts over each time the pointer leaves.
        .task(id: hovering) {
            guard !hovering else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { close() }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.ui(11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var picture: some View {
        let shown = Image(nsImage: preview).resizable().scaledToFit()
            .frame(width: Self.previewSize.width, height: Self.previewSize.height)
            .background(.black.opacity(0.25))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        if let file {
            shown
                .onTapGesture { DownloadManager.shared.open(file); close() }
                .onDrag { NSItemProvider(contentsOf: file) ?? NSItemProvider() }
                .help("Click to open, or drag it into another app")
                .accessibilityLabel("Screenshot").accessibilityAddTraits(.isButton)
        } else {
            shown.accessibilityLabel("Screenshot")
        }
    }
}
