import AppKit
import SwiftUI
import UsunCore

/// Looks for a newer Usun on GitHub, shortly after launch and once a day. It only says so
/// (UpdateNotice, Settings › General): the user downloads and installs it.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    enum Status: Equatable { case unknown, checking, upToDate, failed }

    /// The newest release, if it is newer than this app.
    @Published private(set) var available: AppRelease?
    @Published private(set) var status = Status.unknown
    @Published private(set) var isEnabled = true
    /// The version whose notice was closed; a later one shows again.
    @Published private var dismissed: String?

    let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    /// For development: USUN_PREVIEW_UPDATE=99.0.0 shows the notice of that made-up version.
    /// GitHub isn't asked, and closing the notice isn't remembered.
    private let preview = ProcessInfo.processInfo.environment["USUN_PREVIEW_UPDATE"].flatMap(AppVersion.init)
    private var store: BrowserStore?
    private var schedule: Task<Void, Never>?

    /// What the sidebar shows.
    var notice: AppRelease? { available.flatMap { $0.version.description == dismissed ? nil : $0 } }

    func load(from store: BrowserStore) {
        self.store = store
        isEnabled = ((try? store.setting(SettingKey.checksForUpdates)) ?? nil) != "false"
        dismissed = (try? store.setting(SettingKey.dismissedUpdate)) ?? nil
        reschedule()
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        save(SettingKey.checksForUpdates, enabled ? "true" : "false")
        reschedule()
    }

    func dismissNotice() {
        guard let available else { return }
        dismissed = available.version.description
        guard preview == nil else { return }
        save(SettingKey.dismissedUpdate, available.version.description)
    }

    private func reschedule() {
        schedule?.cancel()
        schedule = nil
        guard isEnabled, !SmokeRunner.isConfigured else { return }
        if preview != nil {
            Task { await check() }
            return
        }
        schedule = Task { [weak self] in
            // Not while the window and its tabs load.
            try? await Task.sleep(for: .seconds(5))
            while !Task.isCancelled {
                await self?.check()
                try? await Task.sleep(for: .seconds(24 * 3600), tolerance: .seconds(600))
            }
        }
    }

    func check() async {
        guard status != .checking else { return }
        if let preview {
            let page = "https://github.com/galto4ir/usun-browser/releases/latest"
            return receive(Data(#"{"tag_name": "\#(preview)", "html_url": "\#(page)"}"#.utf8))
        }
        status = .checking
        var request = URLRequest(url: AppRelease.latestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Usun-Browser", forHTTPHeaderField: "User-Agent")
        // No cookies or cache of its own, and nothing about the user in it.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let answer = try? await session.data(for: request)
        receive((answer?.1 as? HTTPURLResponse)?.statusCode == 200 ? answer?.0 : nil)
    }

    /// GitHub's answer, nil when there was none.
    func receive(_ json: Data?) {
        guard let release = json.flatMap(AppRelease.init(json:)), let current = AppVersion(currentVersion) else {
            status = .failed
            return
        }
        status = .upToDate
        available = release.version > current ? release : nil
    }

    private func save(_ key: String, _ value: String) {
        do { try store?.setSetting(key, to: value) } catch {
            NSLog("Usun: could not save the update setting: %@", "\(error)")
        }
    }
}

/// "Usun 0.3.0 is here", a small piece of deep space at the foot of the sidebar (the same on
/// every theme). It rises in with one sweep of light; nothing in it moves after that, so it
/// costs nothing while it waits. A click opens the download page; ✕ closes it until the next
/// version.
struct UpdateNotice: View {
    let open: (URL) -> Void
    @ObservedObject private var updates = UpdateChecker.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let release = updates.notice {
                UpdateCard(version: release.version.description, open: { open(release.page) }, close: updates.dismissNotice)
                    .id(release.version.description)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 6)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? Theme.crossFade : .spring(response: 0.5, dampingFraction: 0.75), value: updates.notice)
    }
}

private struct UpdateCard: View {
    let version: String
    let open: () -> Void
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var swept = false

    private let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 34, height: 34)
                    .shadow(color: Theme.astralBlue.opacity(0.6), radius: hovering ? 10 : 6)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("New version").font(Theme.ui(11, .medium)).foregroundStyle(Theme.astralBlue)
                    // The narrowest sidebar has room for the name only.
                    ViewThatFits(in: .horizontal) {
                        Text("Usun \(version) is here")
                        Text("Usun \(version)")
                    }
                    .font(Theme.display(13)).foregroundStyle(Theme.foreground).lineLimit(1)
                }
                Spacer(minLength: 12)  // the ✕
            }
            Button(action: open) {
                Label("Download", systemImage: "arrow.down")
                    .font(Theme.ui(12.5, .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 30)
                    .background(Capsule().fill(Theme.signature).brightness(hovering ? 0.06 : 0))
                    .shadow(color: Theme.cosmicViolet.opacity(hovering ? 0.8 : 0.45), radius: hovering ? 10 : 6, y: 2)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Open the download page")
            .pointingHandCursor()
        }
        .padding(12)
        .background { sky }
        .overlay { if !reduceMotion { sweep } }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.signature.opacity(hovering ? 1 : 0.7), lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            CloseGlyph(help: "Hide until the next version", action: close)
                .accessibilityLabel("Hide").padding(5)
        }
        .shadow(color: Theme.cosmicViolet.opacity(0.5), radius: 2.5)  // the sidebar clips a wider one
        .environment(\.colorScheme, .dark)
        .animation(.easeOut(duration: 0.2), value: hovering)
        .onHover { hovering = $0 }
        .onAppear { withAnimation(.easeInOut(duration: 1.1).delay(0.45)) { swept = true } }
    }

    /// Deep Space, lit from two corners, with a few stars.
    private var sky: some View {
        ZStack {
            Theme.background
            RadialGradient(colors: [Theme.nebulaPurple.opacity(0.55), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 190)
            RadialGradient(colors: [Theme.astralBlue.opacity(0.35), .clear], center: .topLeading, startRadius: 0, endRadius: 130)
            Canvas { context, size in
                for (x, y, side) in Self.stars {
                    context.fill(Path(ellipseIn: CGRect(x: x * size.width, y: y * size.height, width: side, height: side)),
                                 with: .color(.white.opacity(0.35 + side * 0.2)))
                }
            }
        }
    }

    /// Where the stars are, as shares of the card, and their size in points.
    private static let stars: [(CGFloat, CGFloat, CGFloat)] = [
        (0.06, 0.62, 1), (0.30, 0.08, 1.5), (0.44, 0.52, 1), (0.58, 0.10, 1), (0.70, 0.50, 1.5),
        (0.78, 0.16, 1), (0.88, 0.44, 2), (0.95, 0.60, 1), (0.03, 0.10, 1), (0.52, 0.94, 1),
    ]

    private var sweep: some View {
        GeometryReader { card in
            LinearGradient(colors: [.clear, .white.opacity(0.28), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 70, height: card.size.height * 2)
                .rotationEffect(.degrees(20))
                .offset(x: swept ? card.size.width + 80 : -150, y: -card.size.height / 2)
        }
        .allowsHitTesting(false)
    }
}

/// Settings › General › Updates.
struct UpdateRows: View {
    let openURL: (String) -> Void
    @ObservedObject private var updates = UpdateChecker.shared

    var body: some View {
        SettingsRow(title: "Usun \(updates.currentVersion)", detail: detail) {
            if let release = updates.available {
                PillButton(title: "Download…", prominent: true) { openURL(release.page.absoluteString) }
            } else {
                PillButton(title: "Check Now") { Task { await updates.check() } }
                    .disabled(updates.status == .checking)
            }
        }
        SettingsRow(title: "Check for new versions", detail: "Asks GitHub at launch and once a day. Nothing about you is sent.", divider: false) {
            Toggle("", isOn: Binding(get: { updates.isEnabled }, set: { updates.setEnabled($0) }))
                .labelsHidden().toggleStyle(.switch)
        }
    }

    private var detail: String {
        if let release = updates.available { return "Version \(release.version.description) is available." }
        switch updates.status {
        case .unknown: return "Not checked yet."
        case .checking: return "Checking…"
        case .upToDate: return "This is the newest version."
        case .failed: return "Couldn't check for a new version. Try again later."
        }
    }
}
