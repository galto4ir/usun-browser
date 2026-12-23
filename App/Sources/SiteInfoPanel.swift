import SwiftUI
import UsunCore

/// The panel behind the address pill's lock: is the connection secure, the site's cookies
/// and data, and what it may do.
struct SiteInfoPanel: View {
    @ObservedObject var model: TabViewModel
    let context: UBProfileContext
    let close: () -> Void

    enum Page: String, CaseIterable { case main, cookies, settings }
    @State var page = Page.main
    @State private var explains = false
    @State private var cookies: [UBCookie]?
    @State private var deleted = false
    @ObservedObject private var permissions = PermissionController.shared

    private var origin: String { LoginOrigin.of(model.url) ?? "" }
    private var site: String {
        origin.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
            Group {
                switch page {
                case .main: main
                case .cookies: cookiePage
                case .settings: settingsPage
                }
            }
            .padding(.vertical, 6)
        }
        .frame(width: 320)
        .font(Theme.ui(13))
        .foregroundStyle(Theme.foreground)
        .background(Theme.panel)
        .environment(\.colorScheme, .dark)
        .onAppear(perform: readCookies)
        // Another site in the tab: this panel is no longer about it.
        .onChange(of: origin) { close() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            if page != .main {
                Button { page = .main } label: {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                        .frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Back")
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(page == .main ? site : page == .cookies ? "Cookies and site data" : "Site settings")
                    .font(Theme.ui(14, .semibold)).lineLimit(1).truncationMode(.head)
                if page != .main { Text(site).font(Theme.ui(11)).foregroundStyle(Theme.muted).lineLimit(1) }
            }
            Spacer(minLength: 8)
            CloseGlyph(help: "Close", action: close)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    // MARK: Main

    @ViewBuilder private var main: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                Image(systemName: model.connection.symbol).frame(width: 18)
                    .foregroundStyle(model.connection == .secure ? Theme.astralBlue : Theme.red)
                Text(model.connection.title).font(Theme.ui(13, .medium)).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(model.connection.detail).foregroundStyle(Theme.muted)
                if explains { Text(explanation).foregroundStyle(Theme.muted) }
                Button(explains ? "Show less" : "Learn more") { explains.toggle() }
                    .buttonStyle(.plain).foregroundStyle(Theme.astralBlue)
            }
            .font(Theme.ui(12)).fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 28)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        ForEach(decided) { permissionRow($0) }
        appRows
        InfoRow(symbol: "circle.grid.2x2", title: "Cookies and site data",
                detail: cookies.map { $0.count == 1 ? "1 cookie" : "\($0.count) cookies" }, leads: true) { page = .cookies }
        InfoRow(symbol: "gearshape", title: "Site settings", detail: nil, leads: true) { page = .settings }
    }

    private var explanation: String {
        switch model.connection {
        case .secure:
            let issuer = model.tab?.certificateIssuer.map { " Its certificate was issued by \($0)." } ?? ""
            return "The page is encrypted between this Mac and the site, so others on the network can't read or change it.\(issuer) This says nothing about who runs the site."
        case .mixed: return "The page itself is encrypted, but some pictures or other parts are not: others on the network could see or change those."
        case .badCertificate: return "Every secure site proves who it is with a certificate. This one's is expired, for another site, or not from a trusted issuer."
        default: return "The page uses http, without encryption: others on the network can read and change what you send and see. A site on this Mac itself (localhost) doesn't use the network."
        }
    }

    private var decided: [SitePermission] { SitePermission.allCases.filter { decision($0) != nil } }

    private func decision(_ kind: SitePermission) -> Bool? {
        permissions.decision(kind, origin: origin, profileID: model.record.profileID)
    }

    private func permissionRow(_ kind: SitePermission) -> some View {
        HStack(spacing: 10) {
            Image(systemName: kind.symbol).font(.system(size: 12)).frame(width: 18).foregroundStyle(Theme.muted)
            Text(kind.title)
            Spacer(minLength: 8)
            PermissionPicker(kind: kind, origin: origin, profileID: model.record.profileID)
        }
        .padding(.horizontal, 14).padding(.vertical, 5)
    }

    /// Other apps' links the site opens without asking.
    private var appRows: some View {
        ForEach(permissions.appSchemes(origin: origin, profileID: model.record.profileID), id: \.self) { scheme in
            HStack(spacing: 10) {
                Image(systemName: "arrow.up.forward.app").font(.system(size: 12)).frame(width: 18).foregroundStyle(Theme.muted)
                Text("Open “\(scheme)” links").lineLimit(1)
                Spacer(minLength: 8)
                AppLinkPicker(scheme: scheme, origin: origin, profileID: model.record.profileID)
            }
            .padding(.horizontal, 14).padding(.vertical, 5)
        }
    }

    // MARK: Cookies

    @ViewBuilder private var cookiePage: some View {
        VStack(alignment: .leading, spacing: 10) {
            if deleted {
                Text("Deleted. Reload the page to start fresh.").foregroundStyle(Theme.astralBlue)
            } else if let cookies {
                Text(cookies.isEmpty ? "This page has no cookies. The site may still keep other data here."
                    : "\(cookies.count == 1 ? "1 cookie is" : "\(cookies.count) cookies are") sent to this page:")
                    .foregroundStyle(Theme.muted)
                if !cookies.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(cookies.enumerated()), id: \.offset) { _, cookie in
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(cookie.name).lineLimit(1).truncationMode(.middle)
                                    Text(cookie.domain).font(Theme.ui(10.5)).foregroundStyle(Theme.muted).lineLimit(1)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: min(CGFloat(cookies.count) * 36, 180))
                }
            } else {
                ProgressView().controlSize(.small)
            }
            Text("Deleting signs you out of the site in this Profile.").foregroundStyle(Theme.muted)
            HStack {
                PillButton(title: "Delete Data", destructive: true, action: deleteData)
                Spacer()
                PillButton(title: "Reload Page") { model.tab?.reload(); close() }
            }
        }
        .font(Theme.ui(12)).fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14).padding(.vertical, 6)
    }

    private func readCookies() {
        context.cookies(forURL: model.url) { cookies = $0.sorted { $0.name < $1.name } }
    }

    private func deleteData() {
        SiteData.delete(model: model, context: context) {
            deleted = true
            readCookies()
        }
    }

    // MARK: Settings

    @ViewBuilder private var settingsPage: some View {
        ForEach(SitePermission.allCases) { permissionRow($0) }
        appRows
        InfoRow(symbol: "list.bullet", title: "All sites", detail: "In Settings › Privacy", leads: true) {
            close()
            permissions.openSettings()
        }
    }
}

enum SiteData {
    /// Deletes the cookies sent to the tab's page and what its site stored in the profile.
    static func delete(model: TabViewModel, context: UBProfileContext, completion: @escaping () -> Void) {
        guard let origin = LoginOrigin.of(model.url) else { return completion() }
        model.tab?.clearStorage(forOrigin: origin)
        context.deleteCookies(forURL: model.url) { _ in completion() }
    }
}

/// Ask, Allow or Block for one permission of one site.
struct PermissionPicker: View {
    let kind: SitePermission
    let origin: String
    let profileID: String
    @ObservedObject private var permissions = PermissionController.shared

    var body: some View {
        Picker("", selection: Binding(
            get: { permissions.decision(kind, origin: origin, profileID: profileID) },
            set: { permissions.set($0, kind, origin: origin, profileID: profileID) }
        )) {
            Text("Ask").tag(Bool?.none)
            Text("Allow").tag(Bool?.some(true))
            Text("Block").tag(Bool?.some(false))
        }
        .labelsHidden().controlSize(.small).fixedSize()
        .accessibilityLabel(kind.title)
    }
}

/// Allow, or back to Ask, for one type of another app's links on one site.
struct AppLinkPicker: View {
    let scheme: String
    let origin: String
    let profileID: String

    var body: some View {
        Picker("", selection: Binding(get: { true }, set: {
            PermissionController.shared.setMayOpenApp($0, scheme: scheme, origin: origin, profileID: profileID)
        })) {
            Text("Ask").tag(false)
            Text("Allow").tag(true)
        }
        .labelsHidden().controlSize(.small).fixedSize()
        .accessibilityLabel("Open \(scheme) links")
    }
}

private struct InfoRow: View {
    let symbol: String
    let title: String
    let detail: String?
    let leads: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 12)).frame(width: 18).foregroundStyle(Theme.muted)
                Text(title)
                Spacer(minLength: 8)
                if let detail { Text(detail).font(Theme.ui(11.5)).foregroundStyle(Theme.muted) }
                if leads { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.muted) }
            }
            .padding(.horizontal, 8).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(hovering ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .padding(.horizontal, 6)
    }
}

extension UBConnection {
    var symbol: String {
        switch self {
        case .secure: "lock.fill"
        case .mixed: "exclamationmark.triangle"
        default: "exclamationmark.triangle.fill"
        }
    }

    var title: String {
        switch self {
        case .secure: "Your connection to this site is secure"
        case .mixed: "Parts of this page are not secure"
        case .badCertificate: "This site's certificate has a problem"
        default: "Your connection to this site is not secure"
        }
    }

    var detail: String {
        switch self {
        case .secure: "What you send, such as passwords or card numbers, is private on its way to this site."
        case .mixed: "Attackers might see or change the images and other parts of this page."
        case .badCertificate: "Someone may be pretending to be this site. Don't enter anything private."
        default: "Don't enter anything private here, such as passwords or card numbers: attackers could steal it."
        }
    }
}

/// Settings › Privacy: every site with an answer in one Profile.
struct SitePermissionList: View {
    @ObservedObject var manager: ProfileManager
    @ObservedObject private var permissions = PermissionController.shared
    @State private var profileID = ""

    var body: some View {
        let sites = (try? permissions.store?.sites(profileID: profileID)) ?? []
        SettingsGroup(title: "Site permissions") {
            SettingsRow(title: "Profile", detail: "Notifications, camera, microphone, location, clipboard and links to other apps. Sites with allowed notifications stay awake while their tab is open.",
                        divider: true) {
                Picker("", selection: $profileID) {
                    ForEach(manager.profiles) { Text($0.name).tag($0.id) }
                }
                .labelsHidden().fixedSize()
            }
            if sites.isEmpty {
                SettingsRow(title: "No sites yet", detail: "A site appears here once you allow or block something.", divider: false) { EmptyView() }
            }
            ForEach(sites) { site in
                ForEach(SitePermission.allCases.filter { site.allowed[$0] != nil }) { kind in
                    SettingsRow(title: LoginOrigin.displayName(site.origin), detail: kind.title) {
                        PermissionPicker(kind: kind, origin: site.origin, profileID: profileID)
                    }
                }
                ForEach(site.appSchemes, id: \.self) { scheme in
                    SettingsRow(title: LoginOrigin.displayName(site.origin), detail: "Open “\(scheme)” links") {
                        AppLinkPicker(scheme: scheme, origin: site.origin, profileID: profileID)
                    }
                }
            }
        }
        .onAppear { if manager.profile(profileID) == nil { profileID = manager.lastUsedProfileID } }
    }
}
