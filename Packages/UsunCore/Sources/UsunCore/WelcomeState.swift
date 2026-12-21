import Foundation

/// Whether the first-launch welcome still has to be shown: set when the app creates its
/// database, cleared when the user finishes or skips the welcome. Installs that existed
/// before never get it.
public enum WelcomeState {
    public static let pendingKey = "welcome.pending"

    /// At launch, after the store is open. `isNewInstall`: the database file did not exist.
    public static func launched(store: BrowserStore, isNewInstall: Bool) throws {
        if isNewInstall { try store.setSetting(pendingKey, to: "1") }
    }

    public static func isPending(in store: BrowserStore) -> Bool {
        ((try? store.setting(pendingKey)) ?? nil) == "1"
    }

    public static func clear(store: BrowserStore) throws {
        try store.setSetting(pendingKey, to: nil)
    }
}
