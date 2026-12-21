import Combine
import Foundation
import UsunCore

/// Ad and tracker blocking for the whole app: loads the bundled list and the saved
/// settings at launch and keeps the engine (UBContentBlocking) in step with them.
final class ContentBlockingSettings: ObservableObject {
    static let shared = ContentBlockingSettings()

    private(set) var model = ContentBlocking(settings: { _ in nil })
    private var store: BrowserStore?

    /// Reads the settings and hands them to the engine, which loads the bundled list
    /// (plus, in a smoke run, the ";"-separated lines in USUN_SMOKE_BLOCK_HOSTS) on a
    /// background queue.
    func load(from store: BrowserStore) {
        self.store = store
        model = ContentBlocking(settings: { (try? store.setting($0)) ?? nil })
        var extraLines: [String] = []
        if SmokeRunner.isConfigured, let extra = ProcessInfo.processInfo.environment["USUN_SMOKE_BLOCK_HOSTS"] {
            extraLines = extra.split(separator: ";").map(String.init)
        }
        if let path = Bundle.main.path(forResource: "blocklist", ofType: "txt", inDirectory: "Blocklist") {
            UBContentBlocking.loadList(atPath: path, extraLines: extraLines)
        } else {
            NSLog("Usun: the bundled blocklist is missing; only smoke hosts will be blocked")
            UBContentBlocking.loadList(atPath: "", extraLines: extraLines)
        }
        apply()
    }

    var isEnabled: Bool { model.isEnabled }

    /// The sites allowed to show ads (Bookmarks › Allow Ads on This Site), sorted.
    var allowedSites: [String] { model.allowedSites.sorted() }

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
        objectWillChange.send()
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
