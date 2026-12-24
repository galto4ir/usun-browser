import AppKit
import LocalAuthentication
import Security
import SwiftUI
import UsunCore

/// The key that seals saved passwords: 32 random bytes in the user's login Keychain.
enum PasswordKeychain {
    private static let service = "Usun Browser Passwords"
    private static let account = "Usun Browser"

    /// The key, made the first time. Throws rather than replacing a key that can't be read,
    /// or one that is gone while passwords sealed with it exist: they would be lost for good.
    static func key(canCreate: () throws -> Bool) throws -> Data {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        var item: CFTypeRef?
        let read = query.merging([kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]) { $1 }
        let status = SecItemCopyMatching(read as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data, data.count == 32 else { throw PasswordStoreError.keyUnavailable("damaged") }
            return data
        case errSecItemNotFound:
            guard try canCreate() else { throw PasswordStoreError.keyMissing }
            var bytes = [UInt8](repeating: 0, count: 32)
            guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
                throw PasswordStoreError.keyUnavailable("no random numbers")
            }
            let add = query.merging([
                kSecValueData as String: Data(bytes),
                kSecAttrLabel as String: "Usun Browser Passwords",
                kSecAttrDescription as String: "The key of the passwords saved in Usun Browser",
            ]) { $1 }
            let added = SecItemAdd(add as CFDictionary, nil)
            guard added == errSecSuccess else { throw PasswordStoreError.keyUnavailable(message(added)) }
            return Data(bytes)
        default:
            throw PasswordStoreError.keyUnavailable(message(status))
        }
    }

    private static func message(_ status: OSStatus) -> String {
        SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
    }
}

/// The password manager between pages, `PasswordStore` and its two small panels: the
/// picker under a login field, and "Save password?" after a login. Main thread. Nothing is
/// filled until the user picks a login, and nothing saved until they say so.
final class PasswordController: ObservableObject {
    static let shared = PasswordController()

    private(set) var store: PasswordStore?
    private var settings: BrowserStore?
    @Published private(set) var offersToSave = true
    /// Bumped when saved logins change (Settings › Passwords reads them again).
    @Published private(set) var revision = 0
    var openSettings: () -> Void = {}

    /// A login sent on a page, until it is clear that it worked. In memory only.
    struct Pending {
        let origin: String
        let username: String
        let password: String
        let sent: Date
    }

    struct Prompt {
        let login: Pending
        let isUpdate: Bool
    }

    private var pending: [String: Pending] = [:]
    /// The username of a sign-in's first step, by tab.
    private var firstStep: [String: (origin: String, username: String, sent: Date)] = [:]
    private var key: Data?
    static let pendingLifetime: TimeInterval = 120

    // MARK: Set up

    func load(from store: BrowserStore) {
        settings = store
        self.store = store.passwords
        offersToSave = ((try? store.setting(SettingKey.offerToSavePasswords)) ?? nil) != "false"
        store.passwords.key = { [weak self, weak passwords = store.passwords] in
            if let key = self?.key { return key }
            // A smoke run never touches the Keychain.
            let key = SmokeRunner.isConfigured
                ? Data(repeating: 7, count: 32)
                : try PasswordKeychain.key(canCreate: { try passwords?.isEmpty() ?? false })
            self?.key = key
            return key
        }
    }

    func setOffersToSave(_ offers: Bool) {
        offersToSave = offers
        do {
            try settings?.setSetting(SettingKey.offerToSavePasswords, to: offers ? "true" : "false")
        } catch {
            NSLog("Usun: could not save the passwords setting: %@", "\(error)")
        }
    }

    func loginsChanged() { revision += 1 }

    // MARK: What pages report

    func handle(_ event: UBLoginEvent, in model: TabViewModel) {
        // Incognito: nothing is filled in, offered or saved.
        guard !model.isIncognito, let origin = LoginOrigin.of(event.url) else { return }
        switch event.kind {
        case .fieldFocused:
            showPicker(for: event, origin: origin, in: model)
        case .fieldLeft:
            hidePickerSoon(of: model)
        case .usernameSubmitted:
            firstStep[model.id] = (origin, event.username, Date())
        case .submitted:
            hidePicker(of: model)
            var username = event.username
            if username.isEmpty, let first = firstStep[model.id], first.origin == origin,
               Date().timeIntervalSince(first.sent) < Self.pendingLifetime {
                username = first.username
            }
            pending[model.id] = Pending(origin: origin, username: username, password: event.password, sent: Date())
        case .formGone:
            offerToSave(in: model)
        case .pageSettled:
            // Still asked for a password: the login most likely failed.
            if event.showsPassword { pending[model.id] = nil } else { offerToSave(in: model) }
        @unknown default:
            break
        }
    }

    /// The tab closed or its page was put to sleep.
    func tabEnded(_ model: TabViewModel) {
        pending[model.id] = nil
        firstStep[model.id] = nil
        hidePicker(of: model)
        if promptTab == model.id { closePrompt() }
    }

    // MARK: Picker

    private var picker: PasswordPanel?
    private var pickerTab: String?
    private var pickerHide: DispatchWorkItem?
    /// The logins the picker shows (smoke tests), empty when it is hidden.
    private(set) var pickerLogins: [LoginRecord] = []
    private var pickerEvent: (frameID: String, origin: String, model: TabViewModel)?

    private func showPicker(for event: UBLoginEvent, origin: String, in model: TabViewModel) {
        guard let store, let view = model.tab?.view, let window = view.window else { return }
        let logins = (try? store.logins(profileID: model.record.profileID, origin: origin)) ?? []
        guard !logins.isEmpty else { return hidePicker() }
        pickerHide?.cancel()
        hidePicker()
        pickerLogins = logins
        pickerTab = model.id
        pickerEvent = (event.frameID, origin, model)

        let field = event.fieldRect
        let width = min(max(field.width, 260), 380)
        let content = PasswordPickerView(
            site: LoginOrigin.displayName(origin), logins: logins,
            pick: { [weak self] in self?.pick($0) },
            manage: { [weak self] in
                self?.hidePicker()
                self?.openSettings()
            }
        ).frame(width: width)
        let panel = PasswordPanel(content: content)
        let size = panel.frame.size
        var origin: NSPoint
        if event.isMainFrame {
            let below = window.convertPoint(toScreen: view.convert(NSPoint(x: field.minX, y: field.minY), to: nil))
            let above = window.convertPoint(toScreen: view.convert(NSPoint(x: field.minX, y: field.maxY), to: nil))
            origin = NSPoint(x: below.x, y: below.y - size.height - 4)
            if let screen = window.screen, origin.y < screen.visibleFrame.minY { origin.y = above.y + 4 }
        } else {
            // A form in a frame: where the frame is in the page isn't known; by the pointer.
            origin = NSEvent.mouseLocation
            origin.y -= size.height + 18
        }
        if let visible = window.screen?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
            origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        }
        panel.setFrameOrigin(origin)
        window.addChildWindow(panel, ordered: .above)
        picker = panel
    }

    /// The user picked a login: fill it into the frame that asked, if it is still there.
    func pick(_ login: LoginRecord) {
        guard let store, let event = pickerEvent, login.origin == event.origin,
              login.profileID == event.model.record.profileID, let tab = event.model.tab else { return hidePicker() }
        hidePicker()
        do {
            let password = try store.password(of: login.id)
            tab.fillLogin(withUsername: login.username, password: password, origin: login.origin, frameID: event.frameID)
            try store.markUsed(login.id)
        } catch {
            Self.show(error)
        }
    }

    /// A moment later: leaving one field for the other shows the picker again at once.
    private func hidePickerSoon(of model: TabViewModel) {
        guard pickerTab == model.id else { return }
        pickerHide?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hidePicker() }
        pickerHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func hidePicker(of model: TabViewModel) {
        if pickerTab == model.id { hidePicker() }
    }

    private func hidePicker() {
        pickerHide?.cancel()
        pickerHide = nil
        picker?.dismiss()
        picker = nil
        pickerTab = nil
        pickerEvent = nil
        pickerLogins = []
    }

    // MARK: Save password?

    private var promptPanel: PasswordPanel?
    private var promptTab: String?
    private var promptProfile: String?
    private var promptTimer: Timer?
    /// What the prompt asks about (smoke tests), nil when it is hidden.
    private(set) var prompt: Prompt?

    private func offerToSave(in model: TabViewModel) {
        guard let login = pending.removeValue(forKey: model.id), offersToSave, let store,
              Date().timeIntervalSince(login.sent) < Self.pendingLifetime,
              let view = model.tab?.view, let window = view.window else { return }
        let offer: PasswordStore.Offer
        do {
            offer = try store.offer(profileID: model.record.profileID, origin: login.origin,
                                    username: login.username, password: login.password)
        } catch {
            NSLog("Usun: could not check a login against the saved ones: %@", "\(error)")
            return
        }
        guard offer != .nothing else { return }
        closePrompt()
        prompt = Prompt(login: login, isUpdate: offer == .update)
        promptTab = model.id
        promptProfile = model.record.profileID
        let content = SavePasswordView(
            site: LoginOrigin.displayName(login.origin), username: login.username, isUpdate: offer == .update,
            save: { [weak self] in self?.answerPrompt(.save) },
            notNow: { [weak self] in self?.answerPrompt(.notNow) },
            never: { [weak self] in self?.answerPrompt(.never) }
        ).frame(width: 330)
        let panel = PasswordPanel(content: content)
        let corner = window.convertPoint(toScreen: view.convert(NSPoint(x: view.bounds.maxX, y: view.bounds.maxY), to: nil))
        panel.setFrameOrigin(NSPoint(x: corner.x - panel.frame.width - 14, y: corner.y - panel.frame.height - 14))
        window.addChildWindow(panel, ordered: .above)
        promptPanel = panel
        // It goes with its tab, and by itself after a while.
        let shown = Date()
        promptTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self, weak view] _ in
            if view?.window == nil || Date().timeIntervalSince(shown) > 45 { self?.closePrompt() }
        }
    }

    enum Answer { case save, notNow, never }

    func answerPrompt(_ answer: Answer) {
        guard let prompt, let profileID = promptProfile, let store else { return closePrompt() }
        closePrompt()
        let login = prompt.login
        do {
            switch answer {
            case .save:
                try store.save(profileID: profileID, origin: login.origin, username: login.username, password: login.password)
            case .never:
                try store.setNeverSaved(true, profileID: profileID, origin: login.origin)
            case .notNow:
                return
            }
            loginsChanged()
        } catch {
            Self.show(error)
        }
    }

    private func closePrompt() {
        promptTimer?.invalidate()
        promptTimer = nil
        promptPanel?.dismiss()
        promptPanel = nil
        prompt = nil
        promptTab = nil
        promptProfile = nil
    }

    // MARK: Showing a password (Settings)

    private var unlockedUntil = Date.distantPast

    /// Touch ID, or the Mac's password; then not again for two minutes.
    func unlock(reason: String, then body: @escaping () -> Void) {
        if Date() < unlockedUntil { return body() }
        let context = LAContext()
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [weak self] ok, _ in
            guard ok else { return }
            DispatchQueue.main.async {
                self?.unlockedUntil = Date().addingTimeInterval(120)
                body()
            }
        }
    }

    /// Copies a password, marked as a secret for clipboard managers, and takes it off the
    /// clipboard after a minute if it is still there.
    static func copy(_ password: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(password, forType: .string)
        board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        let change = board.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
            if board.changeCount == change { board.clearContents() }
        }
    }

    static func show(_ error: Error) {
        NSLog("Usun: passwords: %@", "\(error)")
        guard !SmokeRunner.isConfigured else { return }
        let alert = NSAlert()
        alert.messageText = "Usun couldn't use your saved passwords"
        alert.informativeText = "\(error)"
        alert.runModal()
    }
}

/// A small floating panel over the page that never takes the keyboard from it.
final class PasswordPanel: NSPanel {
    init<Content: View>(content: Content) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        appearance = NSAppearance(named: .darkAqua)
        let hosting = FirstClickHostingView(rootView: content
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.panel))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.12)))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)))
        contentView = hosting
        setContentSize(hosting.fittingSize)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func dismiss() {
        parent?.removeChildWindow(self)
        orderOut(nil)
    }
}

/// The panel is never key: its buttons must work on the first click.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct PasswordPickerView: View {
    let site: String
    let logins: [LoginRecord]
    let pick: (LoginRecord) -> Void
    let manage: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Saved for \(site)")
                .font(Theme.ui(11, .medium)).foregroundColor(Theme.muted).lineLimit(1)
                .padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 4)
            if logins.count > 5 {
                ScrollView { rows }.frame(height: 5 * 42)
            } else {
                rows
            }
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1).padding(.top, 4)
            PanelRow(action: manage) {
                Text("Manage passwords…").font(Theme.ui(12)).foregroundColor(Theme.muted)
            }
        }
        .padding(.bottom, 4)
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(logins) { login in
                PanelRow(action: { pick(login) }) {
                    HStack(spacing: 10) {
                        Image(systemName: "key.fill").font(.system(size: 12)).foregroundColor(Theme.astralBlue)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(login.username.isEmpty ? "No username" : login.username)
                                .font(Theme.ui(13, .medium)).foregroundColor(Theme.foreground).lineLimit(1)
                            Text("••••••••").font(Theme.ui(10)).foregroundColor(Theme.muted)
                        }
                    }
                }
            }
        }
    }
}

private struct PanelRow<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(hovering ? 0.1 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .padding(.horizontal, 4)
    }
}

private struct SavePasswordView: View {
    let site: String
    let username: String
    let isUpdate: Bool
    let save: () -> Void
    let notNow: () -> Void
    let never: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "key.fill").font(.system(size: 15)).foregroundColor(Theme.astralBlue).padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(isUpdate ? "Update password?" : "Save password?")
                        .font(Theme.ui(14, .semibold)).foregroundColor(Theme.foreground)
                    Text(site).font(Theme.ui(12)).foregroundColor(Theme.muted).lineLimit(1)
                    Text(username.isEmpty ? "No username" : username)
                        .font(Theme.ui(12.5)).foregroundColor(Theme.foreground).lineLimit(1)
                }
            }
            HStack(spacing: 8) {
                if !isUpdate { PillButton(title: "Never", action: never) }
                Spacer(minLength: 0)
                PillButton(title: "Not Now", action: notNow)
                PillButton(title: isUpdate ? "Update" : "Save", prominent: true, action: save)
            }
        }
        .padding(14)
    }
}
