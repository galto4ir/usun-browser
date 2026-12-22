import AppKit
import SwiftUI
import UsunCore

/// Settings › Passwords: one Profile's saved logins (search, copy, show, delete), importing
/// them from another browser, and when Usun offers to save. Showing or copying a password
/// asks for Touch ID or the Mac's password.
struct PasswordsPage: View {
    let manager: ProfileManager?

    var body: some View {
        if let manager { PasswordList(manager: manager) }
    }
}

private struct PasswordList: View {
    @ObservedObject var manager: ProfileManager
    @ObservedObject private var controller = PasswordController.shared
    @State private var profileID = ""
    @State private var query = ""
    @State private var logins: [LoginRecord] = []
    @State private var never: [String] = []
    /// The one password shown, by login id.
    @State private var revealed: (id: String, password: String)?
    @State private var deleting: LoginRecord?
    @State private var sources: [ImportController.PasswordSource]?
    @State private var isImporting = false
    @State private var message: (text: String, ok: Bool)?

    private var shown: [LoginRecord] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return logins }
        return logins.filter { login in
            let text = "\(login.origin) \(login.username)".lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsGroup(title: "Saving") {
                SettingsRow(title: "Profile", detail: "Each Profile has its own passwords.") {
                    Picker("", selection: $profileID) {
                        ForEach(manager.profiles) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingsRow(title: "Offer to save passwords", detail: "Asks after you log in to a site.") {
                    BrandToggle(isOn: controller.offersToSave) { controller.setOffersToSave($0) }
                }
                SettingsRow(title: "Import from another browser",
                            detail: "Adds to this Profile. Passwords you already saved here stay as they are.", divider: false) {
                    importControl
                }
            }
            if let message {
                Text(message.text)
                    .font(Theme.ui(12)).foregroundStyle(message.ok ? Theme.astralBlue : Theme.red)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .padding(.leading, 4).padding(.top, -12)
            }
            SettingsGroup(title: logins.isEmpty ? "Passwords" : "Passwords (\(logins.count))") {
                if logins.isEmpty {
                    SettingsRow(title: "No saved passwords", detail: "Log in to a site, or import them above.", divider: false) {
                        EmptyView()
                    }
                } else {
                    TextField("Search sites and usernames", text: $query)
                        .textFieldStyle(.plain).font(Theme.ui(13))
                        .padding(.horizontal, 16).padding(.vertical, 11)
                    Rectangle().fill(.white.opacity(0.07)).frame(height: 1)
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { row($0) }
                    }
                }
            }
            if !never.isEmpty {
                SettingsGroup(title: "Never saved") {
                    ForEach(never, id: \.self) { origin in
                        SettingsRow(title: LoginOrigin.displayName(origin), divider: origin != never.last) {
                            PillButton(title: "Ask Again") {
                                attempt { try $0.setNeverSaved(false, profileID: profileID, origin: origin) }
                            }
                        }
                    }
                }
            }
            Text("Passwords are encrypted on this Mac. The key is in your macOS Keychain.")
                .font(Theme.ui(11.5)).foregroundStyle(.white.opacity(0.5)).padding(.leading, 4).padding(.top, -10)
        }
        .onAppear {
            if manager.profile(profileID) == nil { profileID = manager.lastUsedProfileID }
            reload()
            findSources()
        }
        .onDisappear { revealed = nil }
        // A closed window keeps its views: hide the password with it, and after half a minute.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if note.object as? NSWindow === SettingsWindowController.shared.window { revealed = nil }
        }
        .task(id: revealed?.id) {
            guard revealed != nil, (try? await Task.sleep(for: .seconds(30))) != nil else { return }
            revealed = nil
        }
        .onChange(of: profileID) { revealed = nil; message = nil; reload() }
        .onChange(of: controller.revision) { reload() }
        .alert("Delete this password?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { login in
            Button("Delete", role: .destructive) { attempt { try $0.remove(login.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { login in
            Text(login.username.isEmpty ? login.site : "\(login.username) on \(login.site)")
        }
    }

    @ViewBuilder private var importControl: some View {
        if isImporting || sources == nil {
            ProgressView().controlSize(.small)
        } else if let sources, !sources.isEmpty {
            Menu("Import…") {
                ForEach(sources) { source in
                    Button("\(source.title) (\(source.count))") { importFrom(source) }
                }
            }
            .fixedSize()
        } else {
            Text("None found").font(Theme.ui(12)).foregroundStyle(.white.opacity(0.5))
        }
    }

    private func row(_ login: LoginRecord) -> some View {
        let isRevealed = revealed?.id == login.id
        return SettingsRow(
            title: login.site,
            detail: (login.username.isEmpty ? "No username" : login.username) + (isRevealed ? "\n\(revealed?.password ?? "")" : "")
        ) {
            HStack(spacing: 14) {
                icon(isRevealed ? "eye.slash" : "eye", isRevealed ? "Hide password" : "Show password") {
                    if isRevealed { revealed = nil } else {
                        withPassword(of: login, reason: "show a saved password") { revealed = (login.id, $0) }
                    }
                }
                icon("doc.on.doc", "Copy password") {
                    withPassword(of: login, reason: "copy a saved password") {
                        PasswordController.copy($0)
                        message = ("Copied. It leaves the clipboard in a minute.", true)
                    }
                }
                icon("trash", "Delete") { deleting = login }
            }
        }
    }

    private func icon(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                .frame(width: 20, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }

    private func withPassword(of login: LoginRecord, reason: String, _ body: @escaping (String) -> Void) {
        controller.unlock(reason: reason) {
            do {
                if let password = try controller.store?.password(of: login.id) { body(password) }
            } catch {
                message = ("\(error)", false)
            }
        }
    }

    private func attempt(_ change: (PasswordStore) throws -> Void) {
        do {
            if let store = controller.store { try change(store) }
        } catch {
            message = ("\(error)", false)
        }
        controller.loginsChanged()
    }

    private func reload() {
        guard let store = controller.store, !profileID.isEmpty else { return }
        logins = (try? store.logins(profileID: profileID)) ?? []
        never = (try? store.neverSaved(profileID: profileID)) ?? []
    }

    private func findSources() {
        DispatchQueue.global(qos: .userInitiated).async {
            let found = ImportController.passwordSources()
            DispatchQueue.main.async { sources = found }
        }
    }

    private func importFrom(_ source: ImportController.PasswordSource) {
        guard let store = controller.store else { return }
        isImporting = true
        message = nil
        ImportController.importPasswords(source, into: profileID, passwords: store) { text, ok in
            isImporting = false
            message = (text, ok)
            controller.loginsChanged()
        }
    }
}
