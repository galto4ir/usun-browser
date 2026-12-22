import AppKit
import Combine
import ImageIO
import UniformTypeIdentifiers
import UsunCore

/// Screenshots of one window's focused page (docs/superpowers/specs/2026-12-22-screenshot-design.md):
/// the page freezes under a `ScreenshotOverlay`, the chosen part is copied to the clipboard and
/// saved in the downloads folder, and a `ScreenshotThumbnail` says so. Chromium takes the
/// pictures, so none of Usun's interface is ever in them.
@MainActor
final class ScreenshotController {
    /// A finished screenshot.
    struct Shot {
        let image: CGImage
        /// Nil when it couldn't be saved (it is on the clipboard).
        let file: URL?
        /// The page went on below or beside what fits in one picture.
        let isCut: Bool
    }

    /// The panes' container: the overlay goes over the page in it, the thumbnail in its corner.
    private let container: NSView
    var onError: ((_ message: String, _ detail: String) -> Void)?
    /// The overlay went away: the page gets the keyboard back.
    var onEnd: (() -> Void)?
    /// Smoke runs leave the user's clipboard alone.
    let pasteboard = SmokeRunner.isConfigured ? NSPasteboard.withUniqueName() : NSPasteboard.general

    private weak var model: TabViewModel?
    private(set) var overlay: ScreenshotOverlay?
    private(set) var thumbnail: ScreenshotThumbnail?
    /// The last screenshot finished (smoke runs).
    private(set) var lastShot: Shot?
    /// Counts captures: whatever an ended one was still waiting for is ignored.
    private var run = 0
    private(set) var isCapturing = false
    private var addressSink: AnyCancellable?

    init(container: NSView) {
        self.container = container
    }

    /// A live web page: not the start or History page Usun draws, nor a crashed or unloaded tab.
    static func canCapture(_ model: TabViewModel) -> Bool {
        guard let tab = model.tab, !tab.isClosed, !model.isCrashed, tab.view.window != nil else { return false }
        return !model.url.isEmpty && model.url != "about:blank" && InternalPage(url: model.url) == nil
    }

    // MARK: Start and end

    func start(_ model: TabViewModel) {
        guard !isCapturing, Self.canCapture(model), let tab = model.tab else { return }
        isCapturing = true
        run += 1
        let run = self.run
        self.model = model
        closeThumbnail()
        // The page goes elsewhere or crashes: the picture would no longer be of it.
        addressSink = model.$record.map(\.url).removeDuplicates().dropFirst().map { _ in () }
            .merge(with: model.$isCrashed.filter { $0 }.map { _ in () })
            .sink { [weak self] in self?.cancel() }
        Task { [weak self] in
            let image = await withCheckedContinuation { done in tab.captureVisiblePage { done.resume(returning: $0) } }
            guard let self, self.run == run, self.isCapturing else { return }
            guard let image, tab.view.window != nil else { return self.failed() }
            self.showOverlay(image, over: tab.view)
        }
    }

    private func showOverlay(_ image: CGImage, over page: NSView) {
        let overlay = ScreenshotOverlay(image: image, page: page)
        overlay.frame = container.convert(page.bounds, from: page)
        overlay.onArea = { [weak self] area in
            guard let self, let overlay = self.overlay else { return }
            guard let pixels = Screenshot.crop(area, shownIn: overlay.bounds.size,
                                               image: CGSize(width: image.width, height: image.height)),
                  let cropped = image.cropping(to: pixels) else { return }
            self.finish(cropped)
        }
        overlay.onVisible = { [weak self] in self?.finish(image) }
        overlay.onFull = { [weak self] in self?.captureFullPage() }
        overlay.onCancel = { [weak self] in self?.cancel() }
        container.addSubview(overlay)
        overlay.window?.makeFirstResponder(overlay)
        self.overlay = overlay
    }

    /// Ends the capture under way, if any, with no picture.
    func cancel() {
        guard isCapturing else { return }
        end()
        onEnd?()
    }

    private func end() {
        isCapturing = false
        run += 1
        addressSink = nil
        model = nil
        overlay?.removeFromSuperview()
        overlay = nil
    }

    /// The window shows `model` now (or laid out its panes again).
    func shownPageChanged(to model: TabViewModel?) {
        if isCapturing, model !== self.model { cancel() }
    }

    private func failed() {
        end()
        onError?("This page couldn't be captured", "Chromium didn't return a picture of it. Reload the page and try again.")
    }

    // MARK: Full page

    private func captureFullPage() {
        guard let tab = model?.tab, let overlay else { return }
        overlay.isWorking = true
        let ratio = overlay.window?.backingScaleFactor ?? 2
        let run = self.run
        Task { [weak self] in
            // From the top, unseen under the frozen picture: a header that sticks to the window
            // would otherwise be in the middle of the page. Then back, also if cancelled.
            let position = await Self.scroll(tab, to: .zero)
            let result = await Self.wholePage(of: tab, pixelRatio: ratio) { self?.run == run }
            if position != .zero { _ = await Self.scroll(tab, to: position) }
            guard let self, self.run == run else { return }
            guard let result else { return self.failed() }
            self.finish(result.image, scale: ratio * result.plan.scale, isCut: result.plan.isCut)
        }
    }

    private static func scroll(_ tab: UBTab, to position: NSPoint) async -> NSPoint {
        await withCheckedContinuation { done in tab.scrollPage(to: position) { done.resume(returning: $0) } }
    }

    /// The whole page in one picture; nil if a part couldn't be captured or it is no longer wanted.
    private static func wholePage(of tab: UBTab, pixelRatio: CGFloat,
                                  isWanted: () -> Bool) async -> (image: CGImage, plan: Screenshot.Plan)? {
        let size = await withCheckedContinuation { done in tab.measurePage { done.resume(returning: $0) } }
        let plan = Screenshot.plan(page: size, pixelRatio: pixelRatio)
        var parts: [CGImage] = []
        for slice in plan.slices {
            guard isWanted() else { return nil }
            let part = await withCheckedContinuation { done in
                tab.capturePageRect(slice, scale: plan.scale) { done.resume(returning: $0) }
            }
            guard let part else { return nil }
            parts.append(part)
        }
        let pieces = parts
        return await Task.detached(priority: .userInitiated) { Self.join(pieces) }.value.map { ($0, plan) }
    }

    /// The parts of a page, top to bottom, as one picture.
    private nonisolated static func join(_ parts: [CGImage]) -> CGImage? {
        guard let first = parts.first, parts.count > 1 else { return parts.first }
        let height = parts.reduce(0) { $0 + $1.height }
        guard let space = first.colorSpace.flatMap({ $0.model == .rgb ? $0 : nil }) ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: first.width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        var top = height
        for part in parts {
            top -= part.height
            context.draw(part, in: CGRect(x: 0, y: top, width: part.width, height: part.height))
        }
        return context.makeImage()
    }

    // MARK: Copy and save

    private func finish(_ image: CGImage, scale: CGFloat? = nil, isCut: Bool = false) {
        guard let model else { return }
        let scale = scale ?? overlay.map { CGFloat($0.image.width) / max($0.bounds.width, 1) } ?? 2
        let name = Screenshot.fileName(url: model.url, date: Date())
        // The site only: a page's whole address can hold private tokens, and files get shared.
        let source = LoginOrigin.of(model.url) ?? ""
        end()
        onEnd?()
        let run = self.run
        Task { [weak self] in
            let png = await Task.detached(priority: .userInitiated) { Self.png(image, scale: scale) }.value
            guard let self else { return }
            guard let png else {
                self.onError?("The screenshot couldn't be made", "The picture is too large.")
                return
            }
            self.pasteboard.clearContents()
            self.pasteboard.setData(png, forType: .png)
            var file: URL?
            do {
                file = try await DownloadManager.shared.save(png, suggestedName: name, source: source)
            } catch {
                NSLog("Usun: the screenshot was not saved: %@", "\(error)")
            }
            let shot = Shot(image: image, file: file, isCut: isCut)
            self.lastShot = shot
            // Not over the next capture, if it has begun.
            if self.run == run { self.show(shot) }
        }
    }

    /// `scale` pixels per point, noted in the file so it opens and pastes at its real size.
    private nonisolated static func png(_ image: CGImage, scale: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        let dpi = 72 * scale
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    // MARK: Thumbnail

    private func show(_ shot: Shot) {
        closeThumbnail()
        let thumbnail = ScreenshotThumbnail(shot: shot)
        thumbnail.onClose = { [weak self, weak thumbnail] in
            thumbnail?.removeFromSuperview()
            if self?.thumbnail === thumbnail { self?.thumbnail = nil }
        }
        thumbnail.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(thumbnail)
        NSLayoutConstraint.activate([
            thumbnail.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            thumbnail.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
        ])
        self.thumbnail = thumbnail
        let said = shot.file == nil ? "Screenshot copied, but not saved" : "Screenshot copied and saved to Downloads"
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: said, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func closeThumbnail() {
        thumbnail?.removeFromSuperview()
        thumbnail = nil
    }
}
