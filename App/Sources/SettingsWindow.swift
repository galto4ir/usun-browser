import AppKit
import SwiftUI
import UsunCore

/// Usun Browser › Settings… (⌘,): every app-wide choice in one window, in the brand's
/// deep-space look. A column of sections on the left, the chosen one on the right.
/// Profile settings (name, icon, theme) stay in Edit Profile (⇧⌘,), which this window opens.
final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    /// What the window asks the app to do (it holds no browser window of its own).
    struct Actions {
        var openURL: (String) -> Void = { _ in }
        var importBrowser: () -> Void = {}
        var showHistory: () -> Void = {}
        var clearHistory: () -> Void = {}
        var newProfile: () -> Void = {}
        var editProfile: (String) -> Void = { _ in }
        var showTaskManager: () -> Void = {}
        var showCrashLog: () -> Void = {}
        /// Reloads the page in front (a blocking change shows at once).
        var reloadPage: () -> Void = {}
        var profiles: () -> ProfileManager? = { nil }
    }

    let model = SettingsModel()

    private init() {
        let size = NSSize(width: 760, height: 560)
        let window = SettingsPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        window.title = "Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Theme.nsBackground
        window.identifier = NSUserInterfaceItemIdentifier("usun.settings")
        window.setFrameAutosaveName("UsunSettings")
        super.init(window: window)
        let hosting = NSHostingView(rootView: SettingsView(model: model))
        hosting.sizingOptions = []
        window.contentView = hosting
        window.setContentSize(size)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// Shows the window, on `section` if given.
    func show(_ section: SettingsSection? = nil) {
        if let section { model.section = section }
        model.profiles = model.actions.profiles()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Esc and ⌘W close the window (no browser window is in its responder chain).
private final class SettingsPanel: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, privacy, passwords, extensions, performance, profiles, advanced

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .privacy: "Privacy"
        case .passwords: "Passwords"
        case .extensions: "Extensions"
        case .performance: "Performance"
        case .profiles: "Profiles"
        case .advanced: "Advanced"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .privacy: "hand.raised"
        case .passwords: "key"
        case .extensions: "puzzlepiece.extension"
        case .performance: "bolt"
        case .profiles: "person.2"
        case .advanced: "wrench.and.screwdriver"
        }
    }
}

final class SettingsModel: ObservableObject {
    @Published var section: SettingsSection = .general
    @Published var profiles: ProfileManager?
    var actions = SettingsWindowController.Actions()
}

/// The pages Chromium itself serves in Usun (CEF has no Settings, Extensions or
/// Downloads pages: those are Usun's own).
private let builtInPages: [(url: String, about: String)] = [
    ("chrome://history", "Your history, by day"),
    ("chrome://version", "Usun, Chromium and system versions"),
    ("chrome://gpu", "Graphics acceleration status"),
    ("chrome://net-internals", "Network diagnostics and DNS cache"),
    ("chrome://chrome-urls", "Every other chrome:// page"),
]

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        HStack(spacing: 0) {
            sectionColumn
            Rectangle().fill(Theme.border).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text(model.section.title)
                        .font(Theme.display(26))
                        .foregroundStyle(.white)
                        .padding(.top, 4)
                    page
                }
                .padding(.horizontal, 32)
                .padding(.top, 40)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
        }
        .background(SettingsBackground())
        .font(Theme.ui(13))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private var sectionColumn: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 26, height: 26)
                Text("Settings")
                    .font(Theme.display(15))
            }
            .padding(.leading, 10)
            .padding(.bottom, 16)
            ForEach(SettingsSection.allCases) { section in
                SectionButton(section: section, isSelected: model.section == section) {
                    model.section = section
                }
            }
            Spacer()
        }
        .padding(.top, 44)
        .padding(.horizontal, 12)
        .frame(width: 196)
        .background(Color.black.opacity(0.18))
    }

    @ViewBuilder
    private var page: some View {
        switch model.section {
        case .general: GeneralPage(actions: model.actions)
        case .privacy: PrivacyPage(actions: model.actions, manager: model.profiles)
        case .passwords: PasswordsPage(manager: model.profiles)
        case .extensions: ExtensionsPage(manager: model.profiles)
        case .performance: PerformancePage(actions: model.actions)
        case .profiles: ProfilesPage(manager: model.profiles, actions: model.actions)
        case .advanced: AdvancedPage(actions: model.actions)
        }
    }
}

/// Deep space with a faint violet glow from the bottom right: calm behind a form.
private struct SettingsBackground: View {
    var body: some View {
        ZStack {
            Color(hex: 0x050816)
            RadialGradient(colors: [Theme.cosmicViolet.opacity(0.22), .clear],
                           center: UnitPoint(x: 1, y: 1.1), startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Theme.astralBlue.opacity(0.08), .clear],
                           center: UnitPoint(x: 0.2, y: -0.1), startRadius: 0, endRadius: 420)
        }
        .ignoresSafeArea()
    }
}

private struct SectionButton: View {
    let section: SettingsSection
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: section.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(isSelected ? Theme.astralBlue : .white.opacity(0.7))
                Text(section.title)
                    .font(Theme.ui(13, .medium))
                    .foregroundStyle(.white.opacity(isSelected ? 1 : 0.8))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.white.opacity(isSelected ? 0.1 : hovering ? 0.05 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: Building blocks

/// A rounded group of rows with a small heading above it.
struct SettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(Theme.ui(11, .semibold))
                .tracking(0.6)
                .foregroundStyle(.white.opacity(0.5))
                .padding(.leading, 4)
            VStack(spacing: 0) {
                content
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.white.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.white.opacity(0.08))
            )
        }
    }
}

/// One row: a title and a line about it on the left, its control on the right.
struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String?
    var divider = true
    /// Drawn before the title (a Profile's icon).
    var leading: AnyView?
    @ViewBuilder let control: Control

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                if let leading { leading }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(Theme.ui(13, .medium))
                    if let detail {
                        Text(detail)
                            .font(Theme.ui(11.5))
                            .foregroundStyle(.white.opacity(0.55))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                control
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            if divider {
                Rectangle().fill(.white.opacity(0.07)).frame(height: 1).padding(.leading, 16)
            }
        }
    }
}

/// A capsule button in the brand's style.
struct PillButton: View {
    let title: String
    var prominent = false
    var destructive = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.ui(12, .medium))
                .foregroundStyle(destructive ? Theme.red : .white)
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background {
                    if prominent {
                        Capsule().fill(Theme.signature).opacity(hovering ? 1 : 0.9)
                    } else {
                        Capsule().fill(.white.opacity(hovering ? 0.14 : 0.09))
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A switch tinted with the brand's blue.
struct BrandToggle: View {
    let isOn: Bool
    let set: (Bool) -> Void

    var body: some View {
        Toggle("", isOn: Binding(get: { isOn }, set: set))
            .toggleStyle(.switch)
            .tint(Theme.cosmicViolet)
            .labelsHidden()
            .controlSize(.small)
    }
}

// MARK: Pages

private struct GeneralPage: View {
    let actions: SettingsWindowController.Actions
    @ObservedObject private var search = SearchSettings.shared

    private var downloadsFolder: String {
        (DownloadManager.shared.folder.path as NSString).abbreviatingWithTildeInPath
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsGroup(title: "Default browser") {
                DefaultBrowserRow()
            }
            SettingsGroup(title: "Updates") {
                UpdateRows(openURL: actions.openURL)
            }
            SettingsGroup(title: "Search") {
                SettingsRow(title: "Search engine", detail: "Used by the address bar and the start page.", divider: false) {
                    Picker("", selection: Binding(get: { search.engine }, set: { search.choose($0) })) {
                        ForEach(SearchEngine.allCases, id: \.self) { engine in
                            Text(engine.displayName).tag(engine)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            SettingsGroup(title: "Downloads") {
                SettingsRow(title: "Save files to", detail: downloadsFolder, divider: false) {
                    PillButton(title: "Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([DownloadManager.shared.folder])
                    }
                }
            }
            SettingsGroup(title: "Other browsers") {
                SettingsRow(title: "Import", detail: "Bookmarks, history and logins from Arc, Chrome, Brave and Edge, and Arc's Spaces and tabs.", divider: false) {
                    PillButton(title: "Import…", prominent: true, action: actions.importBrowser)
                }
            }
        }
    }
}

private struct PrivacyPage: View {
    let actions: SettingsWindowController.Actions
    let manager: ProfileManager?
    @ObservedObject private var blocking = ContentBlockingSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsGroup(title: "Ads and trackers") {
                SettingsRow(title: "Block ads and trackers",
                            detail: "Pages load faster and fewer sites follow you around.",
                            divider: !blocking.allowedSites.isEmpty) {
                    BrandToggle(isOn: blocking.isEnabled) {
                        blocking.setEnabled($0)
                        actions.reloadPage()
                    }
                }
                ForEach(Array(blocking.allowedSites.enumerated()), id: \.element) { index, site in
                    SettingsRow(title: site, detail: "Ads allowed", divider: index < blocking.allowedSites.count - 1) {
                        PillButton(title: "Block Again") { blocking.setAllowed(false, site: site) }
                    }
                }
            }
            if blocking.allowedSites.isEmpty {
                Text("To let a site show ads, use Bookmarks › Allow Ads on This Site while you are on it.")
                    .font(Theme.ui(11.5))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.leading, 4)
                    .padding(.top, -14)
            }
            if let manager { SitePermissionList(manager: manager) }
            SettingsGroup(title: "History") {
                SettingsRow(title: "History", detail: "The pages you visited in the current Profile (⌘Y).") {
                    PillButton(title: "Show History", action: actions.showHistory)
                }
                SettingsRow(title: "Clear history", detail: "Open tabs, bookmarks and site data stay.", divider: false) {
                    PillButton(title: "Clear…", destructive: true, action: actions.clearHistory)
                }
            }
        }
    }
}

private struct PerformancePage: View {
    let actions: SettingsWindowController.Actions
    @ObservedObject private var sleep = TabSleepSettings.shared
    @ObservedObject private var pip = PictureInPictureSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsGroup(title: "Memory") {
                SettingsRow(title: "Sleep tabs after",
                            detail: "Tabs you haven't used for this long free their memory. They wake when you return. Playing tabs and tabs you keep awake stay.") {
                    Picker("", selection: Binding(
                        get: { TabSleeper.intervalChoices.firstIndex(of: sleep.interval) ?? 1 },
                        set: { sleep.setInterval(TabSleeper.intervalChoices[$0]) }
                    )) {
                        ForEach(Array(TabSleeper.intervalChoices.enumerated()), id: \.offset) { index, interval in
                            Text(TabSleeper.title(of: interval)).tag(index)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingsRow(title: "Task Manager", detail: "What each tab, Profile and helper uses (⇧Esc).", divider: false) {
                    PillButton(title: "Open", action: actions.showTaskManager)
                }
            }
            SettingsGroup(title: "Video") {
                SettingsRow(title: "Automatic picture in picture",
                            detail: "A video playing in a tab you leave keeps playing in a small window.",
                            divider: false) {
                    BrandToggle(isOn: pip.isEnabled) { pip.setEnabled($0) }
                }
            }
        }
    }
}

private struct ProfilesPage: View {
    let manager: ProfileManager?
    let actions: SettingsWindowController.Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if let manager {
                ProfileList(manager: manager, actions: actions)
            }
            HStack {
                Text("Each Profile has its own tabs, history, logins and theme.")
                    .font(Theme.ui(11.5))
                    .foregroundStyle(.white.opacity(0.5))
                Spacer()
                PillButton(title: "New Profile…", prominent: true, action: actions.newProfile)
            }
            .padding(.leading, 4)
        }
    }
}

private struct ProfileList: View {
    @ObservedObject var manager: ProfileManager
    let actions: SettingsWindowController.Actions

    private func icon(_ profile: ProfileRecord) -> some View {
        ZStack {
            Circle().fill(profile.palette.background.color)
            Circle().strokeBorder(.white.opacity(0.15))
            ProfileIconView(profile: profile, size: 14)
                .environment(\.themePalette, profile.palette)
        }
        .frame(width: 30, height: 30)
    }

    var body: some View {
        SettingsGroup(title: "All Profiles") {
            ForEach(Array(manager.profiles.enumerated()), id: \.element.id) { index, profile in
                SettingsRow(title: profile.name, divider: index < manager.profiles.count - 1,
                            leading: AnyView(icon(profile))) {
                    PillButton(title: "Edit…") { actions.editProfile(profile.id) }
                }
            }
        }
    }
}

private struct AdvancedPage: View {
    let actions: SettingsWindowController.Actions
    @ObservedObject private var devTools = DevToolsSettings.shared

    private func title(_ dock: DevToolsDock) -> String {
        switch dock {
        case .right: "Docked right"
        case .bottom: "Docked bottom"
        case .left: "Docked left"
        case .undocked: "Separate window"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsGroup(title: "Developer") {
                SettingsRow(title: "Developer tools open", detail: "Inspect is ⌥⌘I; ⇧⌥⌘D docks or undocks them.", divider: false) {
                    Picker("", selection: Binding(get: { devTools.layout.dock }, set: { devTools.choose($0) })) {
                        ForEach(DevToolsDock.allCases, id: \.self) { dock in
                            Text(title(dock)).tag(dock)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            SettingsGroup(title: "Built-in pages") {
                ForEach(Array(builtInPages.enumerated()), id: \.offset) { index, page in
                    SettingsRow(title: page.url, detail: page.about, divider: index < builtInPages.count - 1) {
                        PillButton(title: "Open") { actions.openURL(page.url) }
                    }
                }
            }
            SettingsGroup(title: "Troubleshooting") {
                SettingsRow(title: "Crash log", detail: "Every crash Usun noticed, with what it knew. Nothing is sent unless you report it.", divider: false) {
                    PillButton(title: "Show Crash Log", action: actions.showCrashLog)
                }
            }
        }
    }
}
