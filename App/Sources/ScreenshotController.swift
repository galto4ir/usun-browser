import AppKit
import Combine
import ImageIO
import UniformTypeIdentifiers
import UsunCore

/// Screenshots of one window's focused page (docs/superpowers/specs/2026-12-22-screenshot-design.md):
/// the page freezes under a `ScreenshotOverlay`, the user draws an area or takes the whole page,
/// then chooses Copy or Save there, and a `ScreenshotThumbnail` says it is done. Chromium takes
/// the pictures, so none of Usun's interface is ever in them.
@MainActor
final class ScreenshotController {
    /// What to begin with: drawing an area, or the whole page at once.
    enum Mode { case area, fullPage }

    enum Use { case copy, save }

    /// A finished screenshot.
    struct Shot {
        enum Outcome: Equatable {
            case copied
            case saved(URL)
            /// It couldn't be saved, so it was copied: the picture isn't lost.
            case copiedInstead
        }

        let image: CGImage
        let outcome: Outcome

        var file: URL? {
            if case .saved(let file) = outcome { return file }
            return nil
        }
    }

    /// The whole page, captured and waiting for Copy or Save.
    private var wholePage: (image: CGImage, scale: CGFloat)?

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

    func start(_ model: TabViewModel, mode: Mode = .area) {
        guard !isCapturing, Self.canCapture(model), let tab = model.tab else { return }
        isCapturing = true
        run += 1
        let run = self.run
        self.model = model
        closeThumbnail()
        // The page goes elsewhere or crashes: the picture would no longer be of it. The part
        // after # doesn't count: many sites change it while the full page is scrolled to its top.
        addressSink = model.$record.map { $0.url.prefix { $0 != "#" } }.removeDuplicates().dropFirst().map { _ in () }
            .merge(with: model.$isCrashed.filter { $0 }.map { _ in () })
            .sink { [weak self] in self?.cancel() }
        Task { [weak self] in
            let image = await withCheckedContinuation { done in tab.captureVisiblePage { done.resume(returning: $0) } }
            guard let self, self.run == run, self.isCapturing else { return }
            guard let image, tab.view.window != nil else { return self.failed() }
            self.showOverlay(image, over: tab.view)
            if mode == .fullPage { self.captureFullPage() }
        }
    }

    private func showOverlay(_ image: CGImage, over page: NSView) {
        let overlay = ScreenshotOverlay(image: image, page: page)
        overlay.frame = container.convert(page.bounds, from: page)
        overlay.onUse = { [weak self] in self?.use($0) }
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
        wholePage = nil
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
        overlay.phase = .working
        let ratio = overlay.window?.backingScaleFactor ?? 2
        let run = self.run
        Task { [weak self] in
            // From the top, unseen under the frozen picture: a header that sticks to the window
            // would otherwise be in the middle of the page. Then back, also if cancelled.
            let position = await Self.scroll(tab, to: .zero)
            await Self.reveal(tab) { self?.run == run }
            let result = await Self.wholePage(of: tab, pixelRatio: ratio) { self?.run == run }
            if position != .zero { _ = await Self.scroll(tab, to: position) }
            guard let self, self.run == run else { return }
            guard let result else { return self.failed() }
            // A small copy to look at: drawing 100 megapixels would stall the window.
            let room = overlay.previewRoom
            let preview = await Task.detached(priority: .userInitiated) { Screenshot.preview(of: result.image, in: room) }.value
            guard self.run == run else { return }
            self.wholePage = (result.image, ratio * result.plan.scale)
            overlay.phase = .fullPage(preview: preview ?? result.image, isCut: result.plan.isCut)
        }
    }

    private static func scroll(_ tab: UBTab, to position: NSPoint) async -> NSPoint {
        await withCheckedContinuation { done in tab.scrollPage(to: position) { done.resume(returning: $0) } }
    }

    /// Scrolls through the page and back to its top: many sites fade parts in, or load their
    /// pictures, only once they are scrolled to.
    private static func reveal(_ tab: UBTab, isWanted: () -> Bool) async {
        // An endless feed has no end to reach.
        let deadline = Date().addingTimeInterval(20)
        var top = 0.0
        while top >= 0, isWanted(), Date() < deadline {
            top = await withCheckedContinuation { done in tab.revealPage(from: top) { done.resume(returning: $0) } }
        }
        guard isWanted() else { return }
        _ = await scroll(tab, to: .zero)
        await withCheckedContinuation { done in tab.settlePage { done.resume() } }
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

    /// For development (WindowSnapshot).
    func saveFullPage(of model: TabViewModel, to file: URL) {
        start(model, mode: .fullPage)
        Task { [weak self] in
            while let self, self.isCapturing {
                if let page = self.wholePage {
                    try? Self.png(page.image, scale: page.scale)?.write(to: file)
                    try? await Task.sleep(for: .milliseconds(300))
                    WindowSnapshot.save(to: file.deletingPathExtension().path + "-window.png")
                    return self.cancel()
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    // MARK: Copy and save

    /// Copy or Save was chosen for the drawn area or the whole page.
    func use(_ use: Use) {
        guard let overlay else { return }
        if let wholePage { return finish(wholePage.image, scale: wholePage.scale, use) }
        let image = overlay.image
        guard let selection = overlay.selection,
              let pixels = Screenshot.crop(selection, shownIn: overlay.bounds.size,
                                           image: CGSize(width: image.width, height: image.height)),
              let cropped = image.cropping(to: pixels) else { return }
        finish(cropped, scale: CGFloat(image.width) / max(overlay.bounds.width, 1), use)
    }

    private func finish(_ image: CGImage, scale: CGFloat, _ use: Use) {
        guard let model else { return }
        let name = Screenshot.fileName(url: model.url, date: Date())
        // The site only: a page's whole address can hold private tokens, and files get shared.
        let source = model.isIncognito ? "" : LoginOrigin.of(model.url) ?? ""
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
            var outcome = Shot.Outcome.copied
            if use == .save {
                do {
                    outcome = .saved(try await DownloadManager.shared.save(png, suggestedName: name, source: source))
                } catch {
                    NSLog("Usun: the screenshot was not saved: %@", "\(error)")
                    outcome = .copiedInstead
                }
            }
            if outcome == .copied || outcome == .copiedInstead {
                self.pasteboard.clearContents()
                self.pasteboard.setData(png, forType: .png)
            }
            let shot = Shot(image: image, outcome: outcome)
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
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "Screenshot: " + ScreenshotThumbnailView.title(shot.outcome), .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func closeThumbnail() {
        thumbnail?.removeFromSuperview()
        thumbnail = nil
    }
}

extension Screenshot {
    /// A small copy of a picture, at 2x, that fits `room` (points). Of a page too long to be
    /// legible there, its top.
    static func preview(of image: CGImage, in room: CGSize) -> CGImage? {
        let pixels = CGSize(width: image.width, height: image.height)
        guard room.width >= 1, room.height >= 1, pixels.width >= 1 else { return nil }
        // Not narrower than 45% of the room's height: below that the page is only a stripe.
        let longest = pixels.width / 0.45
        let shown = image.cropping(to: CGRect(x: 0, y: 0, width: pixels.width, height: min(pixels.height, longest).rounded(.up))) ?? image
        let scale = min(1, room.width * 2 / CGFloat(shown.width), room.height * 2 / CGFloat(shown.height))
        let width = max(1, Int(CGFloat(shown.width) * scale)), height = max(1, Int(CGFloat(shown.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(shown, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
