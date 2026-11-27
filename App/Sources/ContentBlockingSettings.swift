import Foundation
import UsunCore

/// Ad and tracker blocking for the whole app: loads the bundled list and the saved
/// settings at launch and keeps the engine (UBContentBlocking) in step with them.
final class ContentBlockingSettings {
    static let shared = ContentBlockingSettings()

    private(set) var model = ContentBlocking(settings: { _ in nil })
    private var store: BrowserStore?

    /// Reads the settings and the bundled list (plus, in a smoke run, the hosts in
    /// USUN_SMOKE_BLOCK_HOSTS) and hands them to the engine.
    func load(from store: BrowserStore) {
        self.store = store
        model = ContentBlocking(settings: { (try? store.setting($0)) ?? nil })
        var hosts: [String] = []
        if let url = Bundle.main.url(forResource: "blocklist", withExtension: "txt", subdirectory: "Blocklist"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            hosts = ContentBlocking.hosts(fromBlocklist: text)
        } else {
            NSLog("Usun: the bundled blocklist is missing; nothing will be blocked")
        }
        if SmokeRunner.isConfigured, let extra = ProcessInfo.processInfo.environment["USUN_SMOKE_BLOCK_HOSTS"] {
            hosts += extra.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        }
        UBContentBlocking.setBlockedHosts(hosts)
        apply()
    }

    var isEnabled: Bool { model.isEnabled }

    func setEnabled(_ enabled: Bool) {
        model.isEnabled = enabled
        save()
    }

    func isAllowed(site: String) -> Bool { model.isAllowed(site: site) }

    func setAllowed(_ allowed: Bool, site: String) {
        model.setAllowed(allowed, site: site)
        save()
    }

    private func save() {
        apply()
        guard let store else { return }
        do {
            for (key, value) in model.settings { try store.setSetting(key, to: value) }
        } catch {
            NSLog("Usun: could not save the blocking settings: %@", "\(error)")
        }
    }

    private func apply() {
        UBContentBlocking.enabled = model.isEnabled
        UBContentBlocking.setAllowedSites(model.allowedSites)
    }
}
