import SwiftUI
import UsunCore

/// App menu › Sleep Tabs After (TabSleeper's interval, 15 minutes by default) and the tabs
/// the user keeps awake (a tab's menu › Keep Awake: chat apps that must keep notifying).
final class TabSleepSettings: ObservableObject {
    static let shared = TabSleepSettings()

    /// nil: tabs never sleep on the timer (memory pressure still puts them to sleep).
    @Published private(set) var interval: TimeInterval? = TabSleeper.defaultInterval
    @Published private(set) var keepAwake: Set<String> = []
    private var store: BrowserStore?

    func load(from store: BrowserStore) {
        self.store = store
        interval = TabSleeper.interval(fromSetting: (try? store.setting(SettingKey.tabSleepInterval)) ?? nil)
        if let text = (try? store.setting(SettingKey.keepAwakeTabs)) ?? nil,
           let ids = try? JSONDecoder().decode([String].self, from: Data(text.utf8)) {
            keepAwake = Set(ids)
        }
    }

    func setInterval(_ interval: TimeInterval?) {
        self.interval = interval
        save(SettingKey.tabSleepInterval, TabSleeper.setting(for: interval))
    }

    func isKeptAwake(_ id: String) -> Bool { keepAwake.contains(id) }

    func setKeepAwake(_ id: String, _ awake: Bool) {
        if awake { keepAwake.insert(id) } else { keepAwake.remove(id) }
        let text = (try? JSONEncoder().encode(keepAwake.sorted())).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        save(SettingKey.keepAwakeTabs, text)
    }

    private func save(_ key: String, _ value: String) {
        do {
            try store?.setSetting(key, to: value)
        } catch {
            NSLog("Usun: could not save the sleeping tabs setting: %@", "\(error)")
        }
    }
}

/// A tab menu's "Keep Awake" item: a tick while the tab never sleeps (chat apps that must
/// keep notifying).
struct KeepAwakeToggle: View {
    let tabID: String
    @ObservedObject private var settings = TabSleepSettings.shared

    var body: some View {
        Toggle("Keep Awake", isOn: Binding(
            get: { settings.isKeptAwake(tabID) },
            set: { settings.setKeepAwake(tabID, $0) }
        ))
    }
}
