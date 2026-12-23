import AppKit
import UsunCore

/// A link that belongs to another app: asks on the tab's window ("Open App Store?"), then
/// hands it to macOS. The page stays as it was. Main thread.
final class ExternalLinks {
    static let shared = ExternalLinks()

    /// Opens the link (smoke tests replace it).
    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// As in Chrome: each request uses this up, and the user's next click or key in a
    /// window gives it back. So a site can't ask, or open apps, over and over by itself.
    private var acceptsRequests = true
    private var monitor: Any?

    private init() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
            // Answering the question itself (a sheet) doesn't count.
            if let window = event.window, window.sheetParent == nil { self?.acceptsRequests = true }
            return event
        }
    }

    /// A page asks. `requester`: the address of the frame that did, "" if it isn't known.
    func handle(_ address: String, userGesture: Bool, requester: String, profileID: String, window: NSWindow?) {
        // A tab in the background doesn't ask, and there is one question at a time.
        guard let url = URL(string: address), ExternalLink.mayOpen(url),
              let window, window.isVisible, window.attachedSheet == nil,
              userGesture || acceptsRequests else { return }
        acceptsRequests = false
        if ExternalLink.opensWithoutAsking(url, userGesture: userGesture) { return open(url) }
        guard let app = app(for: url) else {
            if userGesture { showNoApp(url, on: window) }
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        let origin = LoginOrigin.of(requester)
        // Only a site nobody on the network can pretend to be is remembered.
        let remembered = origin.flatMap { ExternalLink.mayRemember(origin: $0) ? $0 : nil }
        let permissions = PermissionController.shared
        if let remembered, permissions.mayOpenApp(scheme: scheme, origin: remembered, profileID: profileID) { return open(url) }
        let site = origin.map(LoginOrigin.displayName)
        ask(url, app: app, detail: "\(site ?? "This page") wants to open this app.",
            always: remembered.map { "Always allow \(LoginOrigin.displayName($0)) to open “\(scheme)” links" }, on: window) { always in
            if always, let remembered {
                permissions.setMayOpenApp(true, scheme: scheme, origin: remembered, profileID: profileID)
            }
        }
    }

    /// The user typed the link or picked it (a bookmark). False: it isn't another app's.
    func openChosen(_ url: URL, window: NSWindow?) -> Bool {
        guard ExternalLink.mayOpen(url) else { return false }
        if ExternalLink.opensWithoutAsking(url, userGesture: true) {
            open(url)
        } else if let window, window.attachedSheet == nil {
            if let app = app(for: url) {
                ask(url, app: app, detail: "This link opens in another app.", always: nil, on: window) { _ in }
            } else {
                showNoApp(url, on: window)
            }
        }
        return true
    }

    private func app(for url: URL) -> URL? {
        let app = NSWorkspace.shared.urlForApplication(toOpen: url)
        // Usun itself can't be the answer.
        return app.flatMap { Bundle(url: $0)?.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : $0 }
    }

    private func ask(_ url: URL, app: URL, detail: String, always: String?, on window: NSWindow, onOpen: @escaping (Bool) -> Void) {
        let name = FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
        let alert = NSAlert()
        alert.messageText = "Open \(name)?"
        alert.informativeText = detail
        alert.icon = NSWorkspace.shared.icon(forFile: app.path)
        alert.addButton(withTitle: "Open \(name)")
        alert.addButton(withTitle: "Cancel")
        if let always {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = always
        }
        alert.beginSheetModal(for: window) { [open] response in
            guard response == .alertFirstButtonReturn else { return }
            onOpen(alert.suppressionButton?.state == .on)
            open(url)
        }
    }

    private func showNoApp(_ url: URL, on window: NSWindow) {
        let alert = NSAlert()
        alert.messageText = "No app can open this link"
        alert.informativeText = "Nothing on this Mac opens “\(url.scheme ?? "")” links."
        alert.beginSheetModal(for: window)
    }
}
