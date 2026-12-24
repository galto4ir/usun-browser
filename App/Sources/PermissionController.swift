import AppKit
import AVFoundation
import SwiftUI
import UserNotifications
import UsunCore

extension SitePermission {
    var engineKind: UBPermissionKind {
        switch self {
        case .notifications: .notifications
        case .camera: .camera
        case .microphone: .microphone
        case .location: .location
        case .clipboard: .clipboard
        }
    }

    var symbol: String {
        switch self {
        case .notifications: "bell.fill"
        case .camera: "video.fill"
        case .microphone: "mic.fill"
        case .location: "location.fill"
        case .clipboard: "doc.on.clipboard.fill"
        }
    }

    /// The page of System Settings › Privacy & Security (or Notifications) for it.
    var systemSettings: URL? {
        switch self {
        case .notifications: URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        case .camera: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")
        case .microphone: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        case .location: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")
        case .clipboard: nil
        }
    }
}

/// What sites may do: asks the user the first time (a small panel over the page), keeps the
/// answer per profile and exact site, and answers the engine from it after that. Main thread.
final class PermissionController: ObservableObject {
    static let shared = PermissionController()

    private(set) var store: SitePermissionStore?
    /// A profile's engine context, to pass answers on to Chromium.
    var context: (String) -> UBProfileContext? = { _ in nil }
    var openSettings: () -> Void = {}
    /// Bumped when an answer changes (Settings, the site panel).
    @Published private(set) var revision = 0

    private struct Waiting {
        let request: UBPermissionRequest
        let origin: String
        let kinds: [SitePermission]
        weak var model: TabViewModel?
    }

    private var waiting: [Waiting] = []

    func load(from store: BrowserStore) { self.store = store.permissions }

    /// The incognito session's own answers, forgotten with it (nil: no such window is open).
    var incognitoStore: () -> SitePermissionStore? = { nil }

    private func store(for profileID: String) -> SitePermissionStore? {
        ProfileRecord.isIncognito(profileID) ? incognitoStore() : store
    }

    // MARK: Answers

    func decision(_ kind: SitePermission, origin: String, profileID: String) -> Bool? {
        // macOS would keep an incognito site's notifications, with its name.
        if kind == .notifications, ProfileRecord.isIncognito(profileID) { return false }
        do {
            return try store(for: profileID)?.decision(kind, origin: origin, profileID: profileID)
        } catch {
            NSLog("Usun: could not read a site permission: %@", "\(error)")
            return false
        }
    }

    /// The user's choice; nil: the site has to ask again.
    func set(_ allowed: Bool?, _ kind: SitePermission, origin: String, profileID: String) {
        if kind == .notifications, ProfileRecord.isIncognito(profileID) { return }
        do {
            try store(for: profileID)?.set(allowed, kind, origin: origin, profileID: profileID)
        } catch {
            NSLog("Usun: could not save a site permission: %@", "\(error)")
            return
        }
        context(profileID)?.setPermission(kind.engineKind, origin: origin, allowed: allowed.map(NSNumber.init(value:)))
        if kind == .notifications, allowed == true { SiteNotifications.shared.askMacOS() }
        revision += 1
    }

    func mayOpenApp(scheme: String, origin: String, profileID: String) -> Bool {
        (try? store(for: profileID)?.mayOpenApp(scheme: scheme, origin: origin, profileID: profileID)) ?? false
    }

    func setMayOpenApp(_ allowed: Bool, scheme: String, origin: String, profileID: String) {
        do {
            try store(for: profileID)?.setMayOpenApp(allowed, scheme: scheme, origin: origin, profileID: profileID)
            revision += 1
        } catch {
            NSLog("Usun: could not save a site permission: %@", "\(error)")
        }
    }

    /// Link types the site opens in their app without asking.
    func appSchemes(origin: String, profileID: String) -> [String] {
        ((try? store(for: profileID)?.sites(profileID: profileID)) ?? []).first { $0.origin == origin }?.appSchemes ?? []
    }

    /// The tab's site may notify: it must stay awake for that.
    func mayNotify(_ model: TabViewModel) -> Bool {
        guard let origin = LoginOrigin.of(model.url) else { return false }
        return decision(.notifications, origin: origin, profileID: model.record.profileID) == true
    }

    // MARK: Requests

    func handle(_ request: UBPermissionRequest, in model: TabViewModel) {
        let kinds = SitePermission.allCases.filter { request.kinds.contains($0.engineKind) }
        guard let origin = LoginOrigin.of(request.origin), !kinds.isEmpty else { return request.answer(.dismiss) }
        waiting.append(Waiting(request: request, origin: origin, kinds: kinds, model: model))
        settle()
    }

    /// Answers every request that needs no question (any more), then asks about the next.
    private func settle() {
        var left: [Waiting] = []
        for item in waiting {
            guard let model = item.model, !item.request.isAnswered else { item.request.answer(.dismiss); continue }
            let answers = item.kinds.map { decision($0, origin: item.origin, profileID: model.record.profileID) }
            if answers.contains(false) {
                item.request.answer(.deny)
            } else if answers.allSatisfy({ $0 == true }) {
                allow(item)
            } else {
                left.append(item)
            }
        }
        waiting = left
        showNext()
    }

    /// The site may; now macOS has to let Usun itself use the camera or microphone.
    private func allow(_ item: Waiting) {
        let media: [(SitePermission, AVMediaType)] = [(.camera, .video), (.microphone, .audio)]
        askMacOS(media.filter { item.kinds.contains($0.0) }) { [weak self] refused in
            guard let refused else { return item.request.answer(.allow) }
            item.request.answer(.dismiss)
            self?.showBlockedByMacOS(refused, in: item.model)
        }
    }

    private func askMacOS(_ media: [(SitePermission, AVMediaType)], then done: @escaping (SitePermission?) -> Void) {
        // A smoke run uses Chromium's fake devices and never makes macOS ask.
        guard let (kind, type) = media.first, !SmokeRunner.isConfigured else { return done(nil) }
        AVCaptureDevice.requestAccess(for: type) { granted in
            DispatchQueue.main.async {
                if granted { self.askMacOS(Array(media.dropFirst()), then: done) } else { done(kind) }
            }
        }
    }

    /// The page went away: nobody waits for the answer.
    func ended(_ request: UBPermissionRequest) {
        waiting.removeAll { $0.request === request }
        settle()
    }

    /// The tab shows another site now, or none (it closed or sleeps).
    func pageLeft(_ model: TabViewModel, for url: String? = nil) {
        let origin = url.flatMap(LoginOrigin.of)
        let gone = waiting.filter { $0.model === model && $0.origin != origin }
        guard !gone.isEmpty else { return }
        waiting.removeAll { item in gone.contains { $0.request === item.request } }
        gone.forEach { $0.request.answer(.dismiss) }
        settle()
    }

    // MARK: The panel

    private var panel: PasswordPanel?
    private var shown: Waiting?
    private var timer: Timer?

    /// What the panel asks (smoke tests); nil when it is hidden.
    var question: (origin: String, kinds: [SitePermission])? { shown.map { ($0.origin, undecided($0)) } }

    private func undecided(_ item: Waiting) -> [SitePermission] {
        guard let model = item.model else { return item.kinds }
        return item.kinds.filter { decision($0, origin: item.origin, profileID: model.record.profileID) == nil }
    }

    /// Asks about the first request whose tab is on screen. A background tab's waits until
    /// the tab is shown, and a panel goes away with its tab and comes back with it.
    private func showNext() {
        let next = waiting.first { $0.model?.tab?.view.window != nil }
        if let shown, let next, shown.request === next.request { return }
        closePanel()
        if waiting.isEmpty {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in self?.settle() }
        }
        guard let next, let model = next.model else { return }
        shown = next
        let content = PermissionQuestionView(
            site: LoginOrigin.displayName(next.origin), kinds: undecided(next),
            answer: { [weak self] in self?.answer($0) }
        ).frame(width: 330)
        panel = present(content, over: model)
    }

    /// Allow (true), Block (false), or not now (nil).
    func answer(_ allowed: Bool?) {
        guard let item = shown, let model = item.model else { return closePanel() }
        let kinds = undecided(item)
        closePanel()
        if let allowed {
            for kind in kinds { set(allowed, kind, origin: item.origin, profileID: model.record.profileID) }
        } else {
            let same = waiting.filter { $0.model === model && $0.origin == item.origin && $0.kinds == item.kinds }
            waiting.removeAll { other in same.contains { $0.request === other.request } }
            same.forEach { $0.request.answer(.dismiss) }
        }
        settle()
    }

    private func closePanel() {
        panel?.dismiss()
        panel = nil
        shown = nil
    }

    /// Top left of the page, near the address.
    private func present<Content: View>(_ content: Content, over model: TabViewModel) -> PasswordPanel? {
        guard let view = model.tab?.view, let window = view.window else { return nil }
        let panel = PasswordPanel(content: content)
        let corner = window.convertPoint(toScreen: view.convert(NSPoint(x: view.bounds.minX, y: view.bounds.maxY), to: nil))
        panel.setFrameOrigin(NSPoint(x: corner.x + 14, y: corner.y - panel.frame.height - 14))
        window.addChildWindow(panel, ordered: .above)
        return panel
    }

    private var blockedPanel: PasswordPanel?

    private func showBlockedByMacOS(_ kind: SitePermission, in model: TabViewModel?) {
        blockedPanel?.dismiss()
        guard let model else { return }
        let content = BlockedByMacOSView(kind: kind) { [weak self] in
            self?.blockedPanel?.dismiss()
            self?.blockedPanel = nil
        }.frame(width: 330)
        blockedPanel = present(content, over: model)
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self, weak panel = blockedPanel] in
            guard let panel, self?.blockedPanel === panel else { return }
            panel.dismiss()
            self?.blockedPanel = nil
        }
    }
}

private struct PermissionQuestionView: View {
    let site: String
    let kinds: [SitePermission]
    let answer: (Bool?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(site).font(Theme.ui(14, .semibold)).foregroundColor(Theme.foreground)
                        .lineLimit(2).truncationMode(.head)
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: kinds.first?.symbol ?? "questionmark").font(.system(size: 12))
                            .foregroundColor(Theme.astralBlue).padding(.top, 1)
                        Text("wants to \(SitePermission.request(kinds))")
                            .font(Theme.ui(12.5)).foregroundColor(Theme.foreground)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                CloseGlyph(help: "Not now") { answer(nil) }
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                PillButton(title: "Block") { answer(false) }
                PillButton(title: "Allow", prominent: true) { answer(true) }
            }
        }
        .padding(14)
    }
}

private struct BlockedByMacOSView: View {
    let kind: SitePermission
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Text("macOS doesn't let Usun use the \(kind.title.lowercased()). Turn it on in System Settings, then try again.")
                    .font(Theme.ui(12.5)).foregroundColor(Theme.foreground).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                CloseGlyph(help: "Close", action: close)
            }
            PillButton(title: "Open System Settings", prominent: true) {
                if let url = kind.systemSettings { NSWorkspace.shared.open(url) }
                close()
            }
        }
        .padding(14)
    }
}

/// The small ✕ of a panel.
struct CloseGlyph: View {
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundColor(Theme.muted)
                .frame(width: 22, height: 22)
                .background(Circle().fill(.white.opacity(hovering ? 0.12 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain).help(help).onHover { hovering = $0 }
    }
}

/// Websites' notifications as macOS ones. A click shows the tab that sent it.
final class SiteNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = SiteNotifications()

    struct Shown: Equatable {
        let id: String
        let title: String
        let body: String
        let site: String
    }

    /// Finds a tab by its id, in any window and profile; and shows it, or (nil: the tab is
    /// gone) opens the site in the profile.
    var findTab: (String) -> TabViewModel? = { _ in nil }
    var open: (TabViewModel?, _ profileID: String, _ origin: String) -> Void = { _, _, _ in }
    /// What a smoke run would have shown: it never posts to the real Notification Center.
    private(set) var smokeShown: [Shown] = []
    private var center: UNUserNotificationCenter? { SmokeRunner.isConfigured ? nil : .current() }

    /// At launch, so a click that started the app arrives.
    func start() { center?.delegate = self }

    /// macOS asks once whether Usun may send notifications.
    func askMacOS() {
        center?.requestAuthorization(options: [.alert, .sound]) { granted, error in
            if !granted { NSLog("Usun: macOS doesn't allow Usun's notifications: %@", error.map { "\($0)" } ?? "turned off") }
        }
    }

    func handle(_ notification: UBPageNotification, in model: TabViewModel) {
        guard let origin = LoginOrigin.of(notification.url) else { return }
        let profileID = model.record.profileID
        // A tag names a notification the site replaces.
        let id = notification.tag.isEmpty
            ? "\(model.id)|\(notification.frameID)|\(notification.number)" : "\(profileID)|\(origin)|\(notification.tag)"
        if notification.isClose {
            center?.removeDeliveredNotifications(withIdentifiers: [id])
            smokeShown.removeAll { $0.id == id }
            return
        }
        let tab = model.tab
        let number = notification.number
        let frameID = notification.frameID
        guard PermissionController.shared.decision(.notifications, origin: origin, profileID: profileID) == true else {
            tab?.sendNotificationEvent("error", number: number, frameID: frameID)
            return
        }
        let shown = Shown(id: id, title: String(notification.title.prefix(200)), body: String(notification.body.prefix(1000)),
                          site: LoginOrigin.displayName(origin))
        guard let center else {
            smokeShown.removeAll { $0.id == id }
            smokeShown.append(shown)
            smokeInfo[id] = ["tab": model.id, "profile": profileID, "origin": origin, "frame": frameID, "number": number]
            tab?.sendNotificationEvent("show", number: number, frameID: frameID)
            return
        }
        let content = UNMutableNotificationContent()
        content.title = shown.title
        content.subtitle = shown.site
        content.body = shown.body
        content.threadIdentifier = origin
        content.sound = notification.silent ? nil : .default
        content.userInfo = ["tab": model.id, "profile": profileID, "origin": origin, "frame": frameID, "number": number]
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { [weak tab] error in
            if let error { NSLog("Usun: could not show a notification: %@", "\(error)") }
            DispatchQueue.main.async {
                tab?.sendNotificationEvent(error == nil ? "show" : "error", number: number, frameID: frameID)
            }
        }
    }

    private var smokeInfo: [String: [AnyHashable: Any]] = [:]

    /// As if the user clicked it (smoke tests).
    func smokeClick(_ id: String) {
        if let info = smokeInfo[id] { clicked(info) }
    }

    private func clicked(_ info: [AnyHashable: Any]) {
        guard let tabID = info["tab"] as? String, let profileID = info["profile"] as? String,
              let origin = info["origin"] as? String else { return }
        let model = findTab(tabID)
        open(model, profileID, origin)
        if let frameID = info["frame"] as? String, let number = info["number"] as? Int {
            model?.tab?.sendNotificationEvent("click", number: number, frameID: frameID)
        }
    }

    // MARK: UNUserNotificationCenterDelegate

    /// Shown while Usun is in front too: the site may be in another tab.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let isClick = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        DispatchQueue.main.async {
            if isClick { self.clicked(info) }
            done()
        }
    }
}
