import AppKit
import SwiftUI

/// "Copied and saved": a small picture of the screenshot in the window's corner. Click it to
/// open the file, drag it to take the file elsewhere. It leaves after 5 seconds, not while
/// the pointer is over it.
final class ScreenshotThumbnail: NSHostingView<ScreenshotThumbnailView> {
    var onClose: (() -> Void)? {
        didSet { rootView.close = { [weak self] in self?.onClose?() } }
    }

    init(shot: ScreenshotController.Shot) {
        super.init(rootView: ScreenshotThumbnailView(preview: Self.preview(of: shot.image), file: shot.file, isCut: shot.isCut))
        appearance = NSAppearance(named: .darkAqua)
    }

    @available(*, unavailable)
    required init(rootView: ScreenshotThumbnailView) { fatalError("use init(shot:)") }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// A small copy, so the thumbnail doesn't draw a picture of 100 megapixels. Of a long
    /// page, its top.
    private static func preview(of image: CGImage) -> NSImage {
        let size = ScreenshotThumbnailView.previewSize
        let shown = image.cropping(to: CGRect(x: 0, y: 0, width: image.width,
                                              height: min(image.height, image.width * Int(size.height) / Int(size.width))))
            ?? image
        let scale = min(1, size.width * 2 / CGFloat(shown.width), size.height * 2 / CGFloat(shown.height))
        let width = max(1, Int(CGFloat(shown.width) * scale)), height = max(1, Int(CGFloat(shown.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return NSImage(cgImage: shown, size: .zero)
        }
        context.interpolationQuality = .high
        context.draw(shown, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: width / 2, height: height / 2)) } ?? NSImage()
    }
}

struct ScreenshotThumbnailView: View {
    static let previewSize = CGSize(width: 220, height: 130)

    let preview: NSImage
    let file: URL?
    let isCut: Bool
    var close: () -> Void = {}
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            picture
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(file == nil ? "Copied, but not saved" : "Copied and saved").font(Theme.ui(12, .medium))
                    if file == nil {
                        note("Usun couldn't write to Downloads.")
                    } else if isCut {
                        note("The page is too long: its end is cut off.")
                    }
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
