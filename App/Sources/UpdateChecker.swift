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

/// "Usun 0.3.0 is available", at the foot of the sidebar. A click opens its download page; ✕
/// (under the pointer) closes it until the next version.
struct UpdateNotice: View {
    let open: (URL) -> Void
    @ObservedObject private var updates = UpdateChecker.shared
    @Environment(\.themePalette) private var palette
    @State private var hovering = false

    var body: some View {
        if let release = updates.notice {
            HStack(spacing: 4) {
                Button { open(release.page) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 14, weight: .medium))
                        Text("Usun \(release.version.description) is available")
                            .font(Theme.ui(12, .medium)).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open the download page")
                .pointingHandCursor()
                Button { updates.dismissNotice() } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                        .frame(width: 18, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(hovering ? 1 : 0)
                .help("Hide until the next version")
                .accessibilityLabel("Hide")
            }
            .foregroundColor(palette.primaryText.color)
            .padding(.leading, 8).padding(.trailing, 6)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(hovering ? palette.selection.color : palette.hover.color)
            )
            .padding(.horizontal, 4)
            .onHover { hovering = $0 }
        }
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
