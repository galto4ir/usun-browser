import AppKit
import SwiftUI
import UsunCore

/// Whether Usun is the Mac's default browser, and becoming it. macOS always asks the user
/// itself; no app can skip that.
@MainActor
final class DefaultBrowser: ObservableObject {
    static let shared = DefaultBrowser()

    @Published private(set) var isDefault = false
    /// macOS is asking the user.
    @Published private(set) var isAsking = false
    /// False on the disk image: macOS couldn't open links with it later.
    let isInstalled = DefaultBrowserPrompt.isInstalled(path: Bundle.main.bundlePath)

    private init() {
        refresh()
        // It may have been changed in System Settings meanwhile.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { DefaultBrowser.shared.refresh() }
        }
    }

    func refresh() {
        let now = Self.opens("http") && Self.opens("https")
        if now != isDefault { isDefault = now }
    }

    /// By bundle id: macOS may name another copy of Usun.
    private static func opens(_ scheme: String) -> Bool {
        guard let url = URL(string: "\(scheme)://example.com"),
              let app = NSWorkspace.shared.urlForApplication(toOpen: url) else { return false }
        return Bundle(url: app)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// macOS asks "Do you want to change your default web browser?"; its answer shows in `isDefault`.
    func ask() async {
        guard isInstalled, !isAsking, !SmokeRunner.isConfigured else { return }
        isAsking = true
        defer { isAsking = false }
        // macOS takes https along with http; asked for by itself only if it didn't.
        for scheme in ["http", "https"] where !Self.opens(scheme) {
            do {
                try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: scheme)
            } catch {
                NSLog("Usun: not made the default browser: %@", "\(error)")  // also when the user says no
                break
            }
        }
        refresh()
    }
}

/// "Make Usun your default browser?", in the window's corner.
struct DefaultBrowserCard: View {
    let close: () -> Void
    @ObservedObject private var browser = DefaultBrowser.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Make Usun your default browser?").font(Theme.ui(14, .semibold))
                    Text("Links from Mail, Messages and other apps will open here. macOS will ask you to confirm.")
                        .font(Theme.ui(12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                Spacer()
                PillButton(title: "Not Now", action: close)
                PillButton(title: "Set as Default", prominent: true) {
                    Task {
                        await browser.ask()
                        close()
                    }
                }
                .disabled(browser.isAsking)
            }
        }
        .padding(16)
        .frame(width: 340)
        .foregroundStyle(Theme.foreground)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .environment(\.colorScheme, .dark)
        // Done in System Settings meanwhile.
        .onChange(of: browser.isDefault) { if browser.isDefault { close() } }
    }
}

/// Settings › General: whether Usun is the default browser, or a button to make it so.
struct DefaultBrowserRow: View {
    @ObservedObject private var browser = DefaultBrowser.shared

    var body: some View {
        SettingsRow(title: "Default browser", detail: detail, divider: false) {
            if browser.isDefault {
                Label("Default", systemImage: "checkmark.circle.fill")
                    .font(Theme.ui(12, .medium)).foregroundStyle(Theme.astralBlue)
            } else {
                PillButton(title: "Set as Default…", prominent: true) { Task { await browser.ask() } }
                    .disabled(browser.isAsking || !browser.isInstalled)
                    .opacity(browser.isInstalled ? 1 : 0.5)
            }
        }
        .onAppear { browser.refresh() }
    }

    private var detail: String {
        if browser.isDefault { return "Links from other apps open in Usun." }
        if !browser.isInstalled { return "Move Usun to your Applications folder first, then open it from there." }
        return "Open links from other apps in Usun."
    }
}
