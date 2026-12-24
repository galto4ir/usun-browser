import AppKit
import UsunCore

/// The profiles (from the store) and their Chromium request contexts; one per app.
/// A profile's context is created the first time a window shows it, then kept until quit.
final class ProfileManager: ObservableObject {
    /// The profiles as saved. Changes (rename, icon) are made to these, never to a preview.
    @Published private(set) var profiles: [ProfileRecord]
    /// Themes being edited (by profile id): shown (`displayedProfile`) but not saved until
    /// `commitPreview`. Only the colour and theme of a preview are used.
    @Published private var previews: [String: ProfileRecord] = [:]
    let store: BrowserStore
    /// The links every window of a profile shares.
    let sidebars: SidebarSync
    /// nil for an incognito session: nothing of it goes to disk.
    private let paths: AppPaths?
    var isIncognito: Bool { paths == nil }
    private var contexts: [String: UBProfileContext] = [:]

    init(store: BrowserStore, paths: AppPaths) throws {
        self.store = store
        sidebars = SidebarSync(store: store)
        self.paths = paths
        profiles = try store.profilesCreatingDefault()
    }

    /// An incognito session: a store and a Chromium context in memory, sharing nothing with
    /// the Profiles. Its windows read everything through this, so they never reach the
    /// user's data. It ends when it is torn down and let go.
    init(incognito: Void) throws {
        store = try BrowserStore.incognito()
        sidebars = SidebarSync(store: store)
        paths = nil
        profiles = try store.profiles()
    }

    /// The site icons on disk (`AppPaths.favicons`); nil in incognito.
    var favicons: FaviconCache? { paths.map { FaviconCache(root: $0.favicons) } }

    /// The profile as saved: what any change starts from.
    func profile(_ id: String) -> ProfileRecord? {
        profiles.first { $0.id == id }
    }

    /// The profile as the window draws it: as saved, with the colour and theme being
    /// edited, if any.
    func displayedProfile(_ id: String) -> ProfileRecord? {
        guard var record = profile(id) else { return nil }
        if let preview = previews[id] {
            record.color = preview.color
            record.theme = preview.theme
        }
        return record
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
    /// created on first use; in memory only for an incognito session. nil if CEF can't
    /// create it: callers must never fall back to an in-memory profile.
    func context(for id: String) -> UBProfileContext? {
        if let context = contexts[id] { return context }
        guard profile(id) != nil else { return nil }
        let made: UBProfileContext?
        if let paths {
            made = UBProfileContext(cachePath: paths.profileDirectory(id: id).path)
        } else {
            made = UBProfileContext(inMemory: ())
        }
        guard let context = made else { return nil }
        contexts[id] = context
        return context
    }

    /// Reads the profiles from the store again and publishes them. For after an import:
    /// the importer inserts its profiles into the store directly.
    func reload() {
        do {
            profiles = try store.profiles()
        } catch {
            NSLog("Usun: could not read the profiles again: %@", "\(error)")
        }
    }

    /// Adds a profile at the end of the list, with the new-profile theme unless told otherwise.
    @discardableResult
    func create(name: String, icon: String, color: String, theme: ProfileTheme = .newProfile) throws -> ProfileRecord {
        let record = ProfileRecord(
            id: ProfileRecord.newID(), name: name, icon: icon, color: color,
            position: (profiles.map(\.position).max() ?? -1) + 1,
            appearance: theme.appearance, intensity: theme.intensity, grain: theme.grain,
            glass: theme.glass
        )
        try store.insertProfile(record)
        profiles.append(record)
        return record
    }

    /// Shows `record`'s colour and theme (being edited) everywhere without saving them;
    /// `commitPreview` saves them.
    func preview(_ record: ProfileRecord) {
        guard profile(record.id) != nil, previews[record.id] != record else { return }
        previews[record.id] = record
    }

    /// Saves the previewed colour and theme of `id` onto its saved record (keeping a name or
    /// icon changed meanwhile) and ends the preview. Nothing to save is not an error. If the
    /// store refuses, the preview ends anyway (the saved theme comes back) and it throws.
    func commitPreview(_ id: String) throws {
        guard let preview = previews.removeValue(forKey: id), var record = profile(id) else { return }
        guard record.color != preview.color || record.theme != preview.theme else { return }
        record.color = preview.color
        record.theme = preview.theme
        try update(record)
    }

    func update(_ record: ProfileRecord) throws {
        try store.updateProfile(record)
        if let index = profiles.firstIndex(where: { $0.id == record.id }) {
            profiles[index] = record
        }
    }

    /// Deletes a profile with its tabs and settings, and records it for folder removal.
    /// If this throws nothing changed. On success the caller closes the profile's tabs in
    /// every window. Its folder is removed at the next launch (`removeDeletedProfileFolders`),
    /// once Chromium has let go of its files. The last profile can't be deleted.
    func delete(_ id: String) throws {
        precondition(profiles.count > 1, "the last profile can't be deleted")
        try store.deleteProfile(id: id)
        profiles.removeAll { $0.id == id }
        previews[id] = nil
        contexts[id] = nil
    }

    /// Removes the folders of profiles deleted earlier (only those `BrowserStore.deleteProfile`
    /// recorded; never a folder just because its profile has no row), with their site icons
    /// (`FaviconCache`), then forgets them. Call at launch, before any context exists.
    func removeDeletedProfileFolders() {
        guard let paths else { return }
        let files = FileManager.default
        let pending: [String]
        do {
            pending = try store.pendingProfileDeletions()
        } catch {
            NSLog("Usun: could not read the deleted profiles: %@", "\(error)")
            return
        }
        guard !pending.isEmpty else { return }
        let existingIDs = Set(profiles.map(\.id))
        // Site icons first: a profile whose icons couldn't be removed stays pending.
        let favicons = FaviconCache(root: paths.favicons)
        var iconsLeft: Set<String> = []
        for id in pending where !existingIDs.contains(id) {
            do {
                try favicons.removeProfile(id)
            } catch {
                NSLog("Usun: could not remove the site icons of a deleted profile %@: %@", id, "\(error)")
                iconsLeft.insert(id)
            }
        }
        let names: [String]
        if files.fileExists(atPath: paths.profilesDirectory.path) {
            do {
                names = try files.contentsOfDirectory(atPath: paths.profilesDirectory.path)
            } catch {
                NSLog("Usun: could not list %@: %@", paths.profilesDirectory.path, "\(error)")
                return
            }
        } else {
            names = []
        }
        let toRemove = AppPaths.profileFoldersToRemove(
            pendingDeletions: pending, existingIDs: existingIDs, folderNames: names
        )
        // Settled: no folder left to remove (removed now, already gone, or the id is a live
        // profile's and must never be removed). A folder that couldn't be removed stays pending.
        var settled = Set(pending).subtracting(toRemove)
        for name in toRemove {
            do {
                try files.removeItem(at: paths.profilesDirectory.appendingPathComponent(name, isDirectory: true))
                settled.insert(name)
            } catch {
                NSLog("Usun: could not remove the folder of a deleted profile %@: %@", name, "\(error)")
            }
        }
        settled.subtract(iconsLeft)
        do {
            try store.clearPendingProfileDeletions(settled)
        } catch {
            NSLog("Usun: could not forget the removed profile folders: %@", "\(error)")
        }
    }

    /// Drops every request context. Called before CEF shuts down.
    func tearDown() {
        contexts.removeAll()
    }
}
