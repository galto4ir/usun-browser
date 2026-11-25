import AppKit
import UsunCore

/// The profiles (from the store) and their Chromium request contexts; one per app.
/// A profile's context is created the first time a window shows it, then kept until quit.
final class ProfileManager: ObservableObject {
    @Published private(set) var profiles: [ProfileRecord]
    let store: BrowserStore
    private let paths: AppPaths
    private var contexts: [String: UBProfileContext] = [:]

    init(store: BrowserStore, paths: AppPaths) throws {
        self.store = store
        self.paths = paths
        profiles = try store.profilesCreatingDefault()
    }

    func profile(_ id: String) -> ProfileRecord? {
        profiles.first { $0.id == id }
    }

    /// The profile the main window showed last, else the first one.
    var lastUsedProfileID: String {
        if let id = (try? store.setting(SettingKey.currentProfile)) ?? nil, profile(id) != nil {
            return id
        }
        return profiles[0].id
    }

    func rememberCurrentProfile(_ id: String) {
        do {
            try store.setSetting(SettingKey.currentProfile, to: id)
        } catch {
            NSLog("Usun: could not remember the current profile: %@", "\(error)")
        }
    }

    /// The profile's Chromium request context (its own cookies, storage and logins),
    /// created on first use. nil if CEF can't create it: callers must never fall back
    /// to an in-memory profile.
    func context(for id: String) -> UBProfileContext? {
        if let context = contexts[id] { return context }
        guard profile(id) != nil,
              let context = UBProfileContext(cachePath: paths.profileDirectory(id: id).path)
        else { return nil }
        contexts[id] = context
        return context
    }

    /// Adds a profile at the end of the list.
    @discardableResult
    func create(name: String, icon: String, color: String) throws -> ProfileRecord {
        let record = ProfileRecord(
            id: ProfileRecord.newID(), name: name, icon: icon, color: color,
            position: (profiles.map(\.position).max() ?? -1) + 1
        )
        try store.insertProfile(record)
        profiles.append(record)
        return record
    }

    func update(_ record: ProfileRecord) throws {
        try store.updateProfile(record)
        if let index = profiles.firstIndex(where: { $0.id == record.id }) {
            profiles[index] = record
        }
    }

    /// Deletes a profile with its tabs and settings. Windows must have closed its tabs
    /// first. Its folder is removed at the next launch (`removeOrphanFolders`), once
    /// Chromium has let go of its files. The last profile can't be deleted.
    func delete(_ id: String) throws {
        precondition(profiles.count > 1, "the last profile can't be deleted")
        try store.deleteProfile(id: id)
        profiles.removeAll { $0.id == id }
        contexts[id] = nil
    }

    /// Removes the folders of deleted profiles. Call at launch, before any context exists.
    func removeOrphanFolders() {
        let files = FileManager.default
        let names = (try? files.contentsOfDirectory(atPath: paths.profilesDirectory.path)) ?? []
        for name in AppPaths.orphanProfileFolders(existingIDs: Set(profiles.map(\.id)), folderNames: names) {
            do {
                try files.removeItem(at: paths.profilesDirectory.appendingPathComponent(name, isDirectory: true))
            } catch {
                NSLog("Usun: could not remove the folder of a deleted profile %@: %@", name, "\(error)")
            }
        }
    }

    /// Drops every request context. Called before CEF shuts down.
    func tearDown() {
        contexts.removeAll()
    }
}
