import AppKit
import ImageIO
import UsunCore

/// The `screenshot` smoke scenario: takes every kind of screenshot of tests/Fixtures/screenshot.html
/// and looks at the saved files' sizes and colours.
@MainActor
final class ScreenshotCheck {
    private struct Problem: Error { let text: String }

    private let state: WindowState
    private let window: NSWindow
    /// The last finished screenshot looked at.
    private var seen: CGImage?

    init(state: WindowState, window: NSWindow) {
        self.state = state
        self.window = window
    }

    /// What went wrong, or nil.
    func run() async -> String? {
        do { try await check() } catch let problem as Problem { return problem.text } catch { return "\(error)" }
        return nil
    }

    private func check() async throws {
        guard let controller = window.windowController as? BrowserWindowController,
              let model = state.selected, let tab = model.tab else { throw Problem(text: "no window or tab") }
        let screenshots = controller.screenshots
        // Room for the points looked at below, wherever the window came up.
        window.setContentSize(NSSize(width: 1100, height: 800))
        try await Task.sleep(for: .seconds(0.5))
        let scale = window.backingScaleFactor
        let page = tab.view.bounds.size

        try checkShortcut()

        // What shows: scrolled by 800, the header (40), then the second (white) band until 1440.
        try await open(screenshots, model)
        // Return selects all that shows, and again copies it; nothing is saved then.
        screenshots.overlay?.keyDown(with: try key(code: 36))
        guard screenshots.overlay?.selection == screenshots.overlay?.bounds else { throw Problem(text: "Return didn't select the page") }
        screenshots.overlay?.keyDown(with: try key(code: 36))
        let visible = try await shot(screenshots, .copy, "visible page")
        try expect(visible, width: page.width * scale, height: page.height * scale, "visible page")
        try expect(visible, at: CGPoint(x: 50, y: 20), scale, 0x00FF00, "visible page's header")
        try expect(visible, at: CGPoint(x: 50, y: 300), scale, 0xFFFFFF, "visible page's band")
        try expect(visible, at: CGPoint(x: 50, y: 660), scale, 0xFF0000, "visible page's next band")
        guard screenshots.thumbnail != nil else { throw Problem(text: "no thumbnail") }
        try await picture("thumbnail")

        // An area over the header's edge.
        try await open(screenshots, model)
        guard let overlay = screenshots.overlay else { throw Problem(text: "no overlay") }
        try await picture("overlay")
        overlay.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 210, y: 130), in: overlay))
        overlay.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 10, y: 30), in: overlay))
        try await picture("selection")
        overlay.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 10, y: 30), in: overlay))
        guard screenshots.isCapturing, screenshots.overlay?.selection == CGRect(x: 10, y: 30, width: 200, height: 100) else {
            throw Problem(text: "the drawn area didn't stay")
        }
        try await picture("area-drawn")
        // ⌘C, as the Edit menu sends it.
        guard NSApp.sendAction(#selector(NSText.copy(_:)), to: window.firstResponder, from: nil) else { throw Problem(text: "⌘C isn't taken") }
        let area = try await shot(screenshots, .copy, "area")
        try expect(area, width: 200 * scale, height: 100 * scale, "area")
        try expect(area, at: CGPoint(x: 5, y: 5), scale, 0x00FF00, "area's header")
        try expect(area, at: CGPoint(x: 5, y: 15), scale, 0xFFFFFF, "area's band")

        try await fullPage(screenshots, model, zoom: 1, "full page")
        // Afterwards the page is as it was.
        try await open(screenshots, model)
        screenshots.overlay?.selectAll(nil)
        screenshots.overlay?.onUse?(.save)
        let after = try await shot(screenshots, .save, "visible page again")
        try expect(after, width: page.width * scale, height: page.height * scale, "visible page after the full one")
        try expect(after, at: CGPoint(x: 50, y: 300), scale, 0xFFFFFF, "band after the full page")
        try expect(after, at: CGPoint(x: 50, y: 660), scale, 0xFF0000, "next band after the full page")

        tab.zoom(.zoomIn)
        try await Task.sleep(for: .seconds(0.5))
        try await fullPage(screenshots, model, zoom: nil, "zoomed full page")
        tab.zoom(.resetZoom)

        // DevTools' own protocol session stays out of it.
        tab.showDevTools()
        try await wait("DevTools") { tab.devToolsIsConnected && tab.devToolsInspectedPageBounds.width > 0 }
        try await Task.sleep(for: .seconds(0.5))
        try await fullPage(screenshots, model, zoom: 1, "full page with DevTools")
        guard tab.devToolsIsConnected else { throw Problem(text: "DevTools were disconnected") }
        tab.closeDevTools()
        try await wait("DevTools to close") { !tab.hasDevTools }

        // Ways out.
        let last = screenshots.lastShot?.image
        try await open(screenshots, model)
        screenshots.overlay?.keyDown(with: try key(code: 53))
        guard !screenshots.isCapturing, screenshots.overlay == nil else { throw Problem(text: "Esc left the overlay") }
        try await open(screenshots, model)
        let address = tab.url
        tab.loadURL(address.prefix { $0 != "#" } + "?elsewhere")
        try await wait("a new address to cancel") { !screenshots.isCapturing }
        tab.goBack()
        try await wait("the first address") { model.url == address }
        try await open(screenshots, model)
        guard let blank = state.newTab(url: URL(string: "about:blank")!) else { throw Problem(text: "no blank tab") }
        guard !screenshots.isCapturing else { throw Problem(text: "another tab left the overlay") }
        guard !ScreenshotController.canCapture(blank) else { throw Problem(text: "the start page can be captured") }
        state.closeTab(blank.id)
        state.select(model.id)
        try await wait("the page again") { self.state.selectedID == model.id && self.state.list.all.count == 1 }
        guard screenshots.lastShot?.image === last else { throw Problem(text: "a cancelled capture was saved") }
    }

    /// ⇧⌘2 as a US keyboard sends it finds the menu item.
    private func checkShortcut() throws {
        let action = #selector(BrowserWindowController.usunCapturePage(_:))
        guard let item = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items).first(where: { $0.action == action }),
              let copy = item.copy() as? NSMenuItem else { throw Problem(text: "no Capture Area… menu item") }
        final class Target: NSObject {
            var hit = false
            @objc func usunCapturePage(_ sender: Any?) { hit = true }
        }
        let target = Target()
        copy.target = target
        let menu = NSMenu()
        menu.addItem(copy)
        // Made (not sent) by the keyboard layout: AppKit doesn't match an event put together by hand.
        let press = CGEvent(keyboardEventSource: nil, virtualKey: 19, keyDown: true)
        press?.flags = [.maskCommand, .maskShift]
        let event = press.flatMap(NSEvent.init(cgEvent:))
        guard let event, menu.performKeyEquivalent(with: event), target.hit else { throw Problem(text: "⇧⌘2 doesn't reach Capture Area…") }
    }

    private func fullPage(_ screenshots: ScreenshotController, _ model: TabViewModel, zoom: CGFloat?, _ what: String) async throws {
        guard let tab = model.tab else { throw Problem(text: "no tab") }
        if zoom == nil {
            try await open(screenshots, model)
            screenshots.overlay?.onFull?()
        } else {
            // As the address box's menu does it.
            let menu = ExtensionList(model: model, context: state.profile, close: {})
            try await picture(menu, "menu")
            menu.capture(.fullPage)
            try await wait("the menu's Full Page") { screenshots.isCapturing }
        }
        try await wait(what, timeout: 20) {
            if case .fullPage = screenshots.overlay?.phase { return true }
            return !screenshots.isCapturing
        }
        guard screenshots.isCapturing else { throw Problem(text: "\(what) cancelled itself") }
        try await picture("full-page")
        screenshots.overlay?.onUse?(.save)
        let image = try await shot(screenshots, .save, what)
        let scale = window.backingScaleFactor
        // The page is 10000 px of its own high, whatever the zoom.
        let unit = zoom.map { $0 * scale } ?? CGFloat(image.height) / 10_000
        guard zoom != nil || unit > scale * 1.05 else { throw Problem(text: "\(what): not zoomed (\(image.height) px)") }
        // Without the scrollbar, if one takes room.
        let width = CGFloat(image.width), room = tab.view.bounds.width * scale
        guard width <= room + 2, width >= room - 20 * scale else { throw Problem(text: "\(what): \(width) px wide of \(room)") }
        try expect(image, width: width, height: 10_000 * unit, what)
        for band in 0..<14 {
            // Near both ends of each band, so a slice out of place shows.
            for y in [60, 690] {
                try expect(image, at: CGPoint(x: 50, y: 40 + band * 700 + y), unit, band % 2 == 0 ? 0xFF0000 : 0xFFFFFF,
                           "\(what), band \(band) at \(y)")
            }
        }
        try expect(image, at: CGPoint(x: 50, y: 9990), unit, 0x0000FF, "\(what)'s footer")
    }

    // MARK: Steps

    /// For development: a picture of the window in USUN_SNAPSHOT_DIR, if set.
    private func picture(_ name: String) async throws {
        guard let dir = ProcessInfo.processInfo.environment["USUN_SNAPSHOT_DIR"], !dir.isEmpty else { return }
        try await Task.sleep(for: .seconds(0.4))
        WindowSnapshot.save(to: "\(dir)/screenshot-\(name).png")
    }

    private func picture(_ menu: ExtensionList, _ name: String) async throws {
        guard let dir = ProcessInfo.processInfo.environment["USUN_SNAPSHOT_DIR"], !dir.isEmpty else { return }
        let panel = PasswordPanel(content: menu)
        panel.setFrameOrigin(NSPoint(x: -4000, y: 0))
        panel.orderFront(nil)
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .seconds(0.5))
        guard let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/screenshot-\(name).png"))
    }

    private func open(_ screenshots: ScreenshotController, _ model: TabViewModel) async throws {
        screenshots.start(model)
        try await wait("the frozen page") { screenshots.overlay != nil }
        window.layoutIfNeeded()
    }

    /// The next finished screenshot, from the (private) clipboard or its file, as `use` says.
    private func shot(_ screenshots: ScreenshotController, _ use: ScreenshotController.Use, _ what: String) async throws -> CGImage {
        try await wait(what, timeout: 20) { screenshots.lastShot != nil && screenshots.lastShot?.image !== self.seen }
        let shot = screenshots.lastShot
        seen = shot?.image
        let data: Data?
        switch (use, shot?.outcome) {
        case (.copy, .copied): data = screenshots.pasteboard.data(forType: .png)
        case (.save, .saved(let file)): data = try? Data(contentsOf: file)
        default: throw Problem(text: "\(what): \(String(describing: shot?.outcome))")
        }
        guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Problem(text: "\(what): no picture") }
        NSLog("Usun screenshot: %@: %d x %d, %@", what, image.width, image.height, shot?.file?.lastPathComponent ?? "copied")
        return image
    }

    private func wait(_ what: String, timeout: TimeInterval = 10, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { throw Problem(text: "timed out waiting for \(what)") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private func key(code: UInt16) throws -> NSEvent {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, characters: "",
                                           charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)
        else { throw Problem(text: "no key event") }
        return event
    }

    private func mouse(_ type: NSEvent.EventType, _ point: CGPoint, in view: NSView) throws -> NSEvent {
        guard let event = NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                             clickCount: 1, pressure: 1) else { throw Problem(text: "no mouse event") }
        return event
    }

    // MARK: Pictures

    private func expect(_ image: CGImage, width: CGFloat, height: CGFloat, _ what: String) throws {
        guard abs(CGFloat(image.width) - width) <= 2, abs(CGFloat(image.height) - height) <= 2 else {
            throw Problem(text: "\(what): \(image.width) x \(image.height), expected \(width) x \(height)")
        }
    }

    /// The colour at `point`, `scale` pixels to its unit, is `rgb`, nearly: Chromium draws in the screen's own
    /// colours (the file has its profile), and many screens can't show pure sRGB green.
    private func expect(_ image: CGImage, at point: CGPoint, _ scale: CGFloat, _ rgb: UInt32, _ what: String) throws {
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let one = image.cropping(to: CGRect(x: (point.x * scale).rounded(), y: (point.y * scale).rounded(), width: 1, height: 1)),
              let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Problem(text: "\(what): no pixel") }
        context.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let expected = [rgb >> 16 & 0xFF, rgb >> 8 & 0xFF, rgb & 0xFF].map(Int.init)
        guard zip(pixel, expected).allSatisfy({ abs(Int($0) - $1) < 100 }) else {
            throw Problem(text: "\(what): colour \(pixel.prefix(3)), expected \(expected)")
        }
    }
}
