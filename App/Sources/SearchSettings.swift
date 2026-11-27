import Foundation
import UsunCore

/// The web search engine: one choice for the whole app (app menu › Search Engine), kept
/// in the settings table. Every window reads `resolver`, so a change applies at once.
final class SearchSettings: ObservableObject {
    static let shared = SearchSettings()

    @Published private(set) var engine: SearchEngine = .default
    private var store: BrowserStore?

    var resolver: AddressResolver { AddressResolver(searchEngine: engine) }

    /// Reads the saved choice (once the store is open).
    func load(from store: BrowserStore) {
        self.store = store
        engine = SearchEngine(setting: (try? store.setting(SettingKey.searchEngine)) ?? nil)
    }

    func choose(_ engine: SearchEngine) {
        self.engine = engine
        do {
            try store?.setSetting(SettingKey.searchEngine, to: engine.rawValue)
        } catch {
            NSLog("Usun: could not save the search engine: %@", "\(error)")
        }
    }
}
