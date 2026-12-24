import AppKit
import SwiftUI
import UsunCore

/// Chrome extensions: what a profile has installed, their popups, the Web Store and
/// chrome://extensions. Main thread.
final class ExtensionController: ObservableObject {
    static let shared = ExtensionController()

    /// Opens a web page in a new tab of the profile.
    var openURL: (_ url: String, _ profileID: String) -> Void = { _, _ in }

    // MARK: Installed

    func installed(in context: UBProfileContext) -> [InstalledExtension] {
        ExtensionCatalog.extensions(settings: context.extensionSettings, profile: URL(fileURLWithPath: context.cachePath),
                                    language: Locale.current.language.languageCode?.identifier ?? "en")
    }

    /// The Web Store, as a tab: its "Add to Chrome" works there, Chrome's question included.
    func showStore(profileID: String) {
        openURL(InstalledExtension.storeURL, profileID)
    }

    /// chrome://extensions: turn on and off, remove, update, site access, load a folder.
    func showManager(_ context: UBProfileContext, profileID: String, of id: String? = nil) {
        show(id.map { "chrome://extensions/?id=\($0)" } ?? "chrome://extensions/", context, profileID: profileID)
    }

    private func show(_ url: String, _ context: UBProfileContext, profileID: String) {
        UBExtensionWindow.showURL(url, profile: context) { [weak self] in self?.openURL($0, profileID) }
    }

    // MARK: Popup

    private(set) var popup: ExtensionPopupPanel?

    /// The user clicked an extension: its popup over the page, else its options.
    func open(_ item: InstalledExtension, over model: TabViewModel, context: UBProfileContext) {
        closePopup()
        let profileID = model.record.profileID
        guard let url = item.popupURL else {
            if let options = item.optionsURL { openURL(options, profileID) } else { showManager(context, profileID: profileID, of: item.id) }
            return
        }
        guard let page = model.tab, let window = page.view.window else { return }
        let panel = ExtensionPopupPanel(url: url, page: page, context: context) { [weak self] in self?.openURL($0, profileID) }
        panel.onEnd = { [weak self, weak panel] in
            if self?.popup === panel { self?.popup = nil }
        }
        popup = panel
        panel.show(over: page.view, in: window)
    }

    func closePopup() { popup?.end() }
}

/// An extension's popup, at the top left of the page. It takes the keyboard, and closes when
/// the user clicks elsewhere, presses Esc, or it closes itself.
final class ExtensionPopupPanel: NSPanel, UBTabDelegate {
    let popup: UBExtensionPopup
    var onEnd: (() -> Void)?
    private let openURL: (String) -> Void
    private var ended = false
    /// The panel's top left corner on screen: it grows down and to the right.
    private var corner = NSPoint.zero

    init(url: String, page: UBTab, context: UBProfileContext, openURL: @escaping (String) -> Void) {
        popup = UBExtensionPopup(popupURL: url, page: page, profile: context)
        self.openURL = openURL
        super.init(contentRect: NSRect(x: 0, y: 0, width: 320, height: 160), styleMask: [.borderless], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hasShadow = true
        backgroundColor = .white
        popup.delegate = self
        popup.onSize = { [weak self] in self?.fit($0) }
        popup.view.frame = contentLayoutRect
        popup.view.autoresizingMask = [.width, .height]
        contentView?.addSubview(popup.view)
    }

    override var canBecomeKey: Bool { true }

    func show(over view: NSView, in window: NSWindow) {
        corner = window.convertPoint(toScreen: view.convert(NSPoint(x: view.bounds.minX, y: view.bounds.maxY), to: nil))
        corner.x += 14
        corner.y -= 14
        fit(frame.size)
        window.addChildWindow(self, ordered: .above)
        if !SmokeRunner.isConfigured { makeKeyAndOrderFront(nil) }
    }

    private func fit(_ size: NSSize) {
        var target = NSRect(x: corner.x, y: corner.y - size.height, width: size.width, height: size.height)
        if let screen = (parent ?? self).screen?.visibleFrame {
            target.origin.x = max(screen.minX, min(target.minX, screen.maxX - target.width))
            target.origin.y = max(screen.minY, target.minY)
        }
        setFrame(target, display: true)
    }

    func end() {
        guard !ended else { return }
        ended = true
        popup.delegate = nil
        popup.close()
        parent?.removeChildWindow(self)
        orderOut(nil)
        onEnd?()
    }

    override func resignKey() {
        super.resignKey()
        // Its own menus and dialogs take the keyboard too: they belong to it.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isKeyWindow, self.attachedSheet == nil, NSApp.keyWindow?.parent !== self else { return }
            if NSApp.isActive, NSApp.keyWindow == nil { return }
            self.end()
        }
    }

    override func cancelOperation(_ sender: Any?) { end() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "w" {
            end()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53 { return end() }  // Esc: the page would keep it
        super.sendEvent(event)
    }

    // MARK: UBTabDelegate

    func tabDidChangeState(_ tab: UBTab) {}
    func tabDidClose(_ tab: UBTab) { end() }

    func tab(_ tab: UBTab, wantsNewTabWithURL url: String, background: Bool) {
        openURL(url)
        end()
    }
}

/// The button at the address pill's end: screenshots and the profile's extensions.
struct ExtensionsButton: View {
    let model: TabViewModel
    let context: UBProfileContext
    @State private var showing = false
    @State private var hovering = false
    @Environment(\.themePalette) private var palette

    var body: some View {
        Button { showing.toggle() } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(palette.secondaryText.color)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(hovering || showing ? palette.hover.color : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, 4)
        .help("Screenshots and extensions").accessibilityLabel("Screenshots and extensions")
        .onHover { hovering = $0 }
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            ExtensionList(model: model, context: context) { showing = false }
        }
    }
}

struct ExtensionList: View {
    let model: TabViewModel
    let context: UBProfileContext
    let close: () -> Void

    var body: some View {
        let controller = ExtensionController.shared
        let profileID = model.record.profileID
        // None run in incognito: only the captures are left.
        let items = model.isIncognito ? [] : controller.installed(in: context).filter(\.isEnabled)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                CaptureTile(title: "Capture Area", symbol: "camera.viewfinder", help: "Draw a rectangle, then copy or save it (⇧⌘2)") { capture(.area) }
                CaptureTile(title: "Full Page", symbol: "doc.text.viewfinder", help: "Capture the whole page, top to bottom") { capture(.fullPage) }
            }
            .disabled(!ScreenshotController.canCapture(model))
            .padding([.horizontal, .top], 12).padding(.bottom, model.isIncognito ? 8 : 4)
            if !model.isIncognito {
                HStack {
                    Text("Extensions").font(Theme.ui(14, .semibold))
                    Spacer()
                    CloseGlyph(help: "Close", action: close)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                if items.isEmpty {
                    Text("No extensions in this Profile yet.").font(Theme.ui(12)).foregroundStyle(Theme.muted)
                        .padding(.horizontal, 14).padding(.vertical, 12)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(items) { item in
                                Row(action: {
                                    close()
                                    // The popover has to be gone before the popup takes the keyboard.
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                        controller.open(item, over: model, context: context)
                                    }
                                }) {
                                    ExtensionIcon(item: item, size: 20)
                                    Text(item.name).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .frame(height: min(CGFloat(items.count) * 36 + 8, 330))
                }
                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                Row(action: { close(); controller.showStore(profileID: profileID) }) {
                    Image(systemName: "bag").frame(width: 20).foregroundStyle(Theme.muted)
                    Text("Chrome Web Store")
                    Spacer(minLength: 0)
                }
                Row(action: { close(); controller.showManager(context, profileID: profileID) }) {
                    Image(systemName: "gearshape").frame(width: 20).foregroundStyle(Theme.muted)
                    Text("Manage extensions")
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.bottom, 4)
        .frame(width: 280)
        .font(Theme.ui(13)).foregroundStyle(Theme.foreground)
        .background(Theme.panel)
        .environment(\.colorScheme, .dark)
    }

    func capture(_ mode: ScreenshotController.Mode) {
        close()
        // The popover has to be gone before the frozen page takes the keyboard.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            guard let window = model.tab?.view.window?.windowController as? BrowserWindowController else { return }
            window.screenshots.start(model, mode: mode)
        }
    }

    private struct CaptureTile: View {
        let title: String
        let symbol: String
        let help: String
        let action: () -> Void
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            Button(action: action) {
                VStack(spacing: 5) {
                    Image(systemName: symbol).font(.system(size: 18, weight: .regular)).frame(height: 22)
                    Text(title).font(Theme.ui(11.5, .medium))
                }
                .frame(maxWidth: .infinity).frame(height: 58)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(hovering && isEnabled ? 0.16 : 0.08)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).opacity(isEnabled ? 1 : 0.4).help(help).onHover { hovering = $0 }
        }
    }

    private struct Row<Content: View>: View {
        let action: () -> Void
        @ViewBuilder let content: Content
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 10) { content }
                    .padding(.horizontal, 8).frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(hovering ? 0.08 : 0)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }.padding(.horizontal, 6)
        }
    }
}

struct ExtensionIcon: View {
    let item: InstalledExtension
    let size: CGFloat

    var body: some View {
        if let icon = item.icon, let image = NSImage(contentsOf: icon) {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size)
        } else {
            Image(systemName: "puzzlepiece.extension.fill").foregroundStyle(Theme.muted).frame(width: size, height: size)
        }
    }
}

/// Settings › Extensions.
struct ExtensionsPage: View {
    let manager: ProfileManager?

    var body: some View {
        if let manager { ExtensionSettings(manager: manager) }
    }
}

private struct ExtensionSettings: View {
    @ObservedObject var manager: ProfileManager
    @State private var profileID = ""
    @State private var items: [InstalledExtension] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsGroup(title: "Add") {
                SettingsRow(title: "Profile", detail: "Each Profile has its own extensions.") {
                    Picker("", selection: $profileID) {
                        ForEach(manager.profiles) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingsRow(title: "Chrome Web Store", detail: "Choose Add to Chrome there: the extension is added to this Profile.") {
                    PillButton(title: "Open Store", prominent: true) {
                        act { _ in ExtensionController.shared.showStore(profileID: profileID) }
                    }
                }
                SettingsRow(title: "Manage", detail: "Turn off, remove or update extensions, and choose which sites they may read.", divider: false) {
                    PillButton(title: "Manage…") { act { ExtensionController.shared.showManager($0, profileID: profileID) } }
                }
            }
            SettingsGroup(title: items.isEmpty ? "Installed" : "Installed (\(items.count))") {
                if items.isEmpty {
                    SettingsRow(title: "No extensions", divider: false) { EmptyView() }
                }
                ForEach(items) { item in
                    SettingsRow(title: item.name, detail: item.isEnabled ? item.version : "\(item.version) · Off",
                                divider: item.id != items.last?.id, leading: AnyView(ExtensionIcon(item: item, size: 24))) {
                        PillButton(title: "Details…") { act { ExtensionController.shared.showManager($0, profileID: profileID, of: item.id) } }
                    }
                }
            }
            Text("Extensions can read and change the pages you allow them on. Add only those you trust. "
                + "Usun isn't Chrome: some extensions, such as tab managers and side panels, work only partly or not at all.")
                .font(Theme.ui(11.5)).foregroundStyle(.white.opacity(0.5)).padding(.leading, 4).padding(.top, -10)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear {
            if manager.profile(profileID) == nil { profileID = manager.lastUsedProfileID }
            reload()
        }
        .onChange(of: profileID) { reload() }
        // Back from Chrome's window, where they are added and removed.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in reload() }
    }

    private func reload() { act { items = ExtensionController.shared.installed(in: $0) } }

    private func act(_ body: (UBProfileContext) -> Void) {
        if let context = manager.context(for: profileID) { body(context) }
    }
}
