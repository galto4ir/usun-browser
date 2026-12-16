import Foundation

/// Writes what was read from another browser into the store, as new Profiles. Use it
/// from the main thread, like `BrowserStore`.
public struct Importer {
    private let store: BrowserStore
    private let now: @Sendable () -> Date

    public init(store: BrowserStore, now: @escaping @Sendable () -> Date = Date.init) {
        self.store = store
        self.now = now
    }

    /// Creates one new Profile per ImportedProfile (name, icon and colour from it, or the
    /// next from ProfilePalette, and its theme, or `ProfileTheme.newProfile`), then its
    /// favorites, Pinned folders and tabs, Today tabs, bookmarks and history, each in its own
    /// transaction: a failure is recorded in `problems` and the rest still runs. Cookies
    /// are not written here (the engine does that): the summary only counts them.
    ///
    /// It never merges into an existing Profile. If the Profile itself can't be created,
    /// its summary has an empty `profileID` and nothing of it is imported.
    public func run(_ profiles: [ImportedProfile]) -> ImportSummary {
        ImportSummary(profiles: profiles.map { run($0) })
    }

    /// The same for one profile, so the app can import one per main-queue turn and keep
    /// the window drawing between them.
    public func run(_ imported: ImportedProfile) -> ImportSummary.Profile {
        let date = now()
        let trimmed = imported.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var summary = ImportSummary.Profile(
            profileID: "", name: trimmed.isEmpty ? "Imported Profile" : trimmed,
            cookiesFound: imported.cookies.count, savedPasswords: imported.savedPasswordCount
        )

        do {
            var profileID = ""
            var count = 0
            try store.database.transaction {
                profileID = try createProfile(
                    named: summary.name, icon: imported.icon, color: imported.color,
                    theme: imported.theme ?? .newProfile
                )
                let (tabs, folders) = records(of: imported, profileID: profileID, at: date)
                try store.replaceOpenTabs(profileID: profileID, with: tabs, folders: folders)
                count = tabs.count
            }
            summary.profileID = profileID
            summary.tabs = count
        } catch {
            summary.problems.append("The profile could not be created: \(error)")
            return summary
        }

        let bookmarks = imported.bookmarks.filter { HistoryStore.isRecorded($0.url) }
        if !bookmarks.isEmpty {
            do {
                try store.database.transaction {
                    for bookmark in bookmarks {
                        try store.bookmarks.add(BookmarkRecord(
                            profileID: summary.profileID, url: bookmark.url, title: bookmark.title,
                            created: bookmark.created ?? date
                        ))
                    }
                }
                // One bookmark per URL: duplicates collapsed.
                summary.bookmarks = Set(bookmarks.map { URLCredentials.removed(from: $0.url) }).count
            } catch {
                summary.problems.append("Bookmarks could not be imported: \(error)")
            }
        }

        if !imported.history.isEmpty {
            do {
                summary.history = try store.history.importEntries(imported.history, profileID: summary.profileID)
            } catch {
                summary.problems.append("History could not be imported: \(error)")
            }
        }
        return summary
    }

    /// Inserts a new profile after the existing ones and returns its id. A missing icon
    /// or colour is the palette's next, given the profiles that exist by now (those
    /// created earlier in this run too). The theme's intensity and grain are clamped to 0…1.
    private func createProfile(named name: String, icon: String?, color: String?, theme: ProfileTheme) throws -> String {
        let existing = try store.profiles()
        let suggestion = ProfilePalette.suggestion(existing: existing)
        var id = ProfileRecord.newID()
        while existing.contains(where: { $0.id == id }) { id = ProfileRecord.newID() }
        func unit(_ value: Double) -> Double { value.isFinite ? min(max(value, 0), 1) : 0 }
        try store.insertProfile(ProfileRecord(
            id: id, name: name,
            icon: icon.flatMap { $0.isEmpty ? nil : $0 } ?? suggestion.icon,
            color: color.flatMap { $0.isEmpty ? nil : $0 } ?? suggestion.color,
            position: (existing.map(\.position).max() ?? -1) + 1,
            appearance: theme.appearance, intensity: unit(theme.intensity), grain: unit(theme.grain),
            glass: unit(theme.glass)
        ))
        return id
    }

    /// What a folder without a name is called.
    static let untitledFolder = "Untitled Folder"

    /// The favorites in order in `.favorite`; Pinned as a tree, each folder a new
    /// `FolderRecord` (open) and the tabs and folders of each parent numbered 0…n-1
    /// together; Today in order. Tabs that aren't web or file pages are left out (as
    /// everywhere else in the store); folders are kept even when they end up empty.
    private func records(
        of imported: ImportedProfile, profileID: String, at date: Date
    ) -> (tabs: [TabRecord], folders: [FolderRecord]) {
        var tabs: [TabRecord] = []
        var folders: [FolderRecord] = []
        func record(_ tab: ImportedTab, _ section: TabSection, _ position: Int, folder: String? = nil) -> TabRecord {
            TabRecord(
                profileID: profileID, section: section, position: position, folderID: folder, url: tab.url,
                title: tab.title, customTitle: tab.customTitle, lastActive: tab.lastActive ?? date, created: date
            )
        }
        func flat(_ list: [ImportedTab], _ section: TabSection) {
            for (position, tab) in list.filter({ HistoryStore.isRecorded($0.url) }).enumerated() {
                tabs.append(record(tab, section, position))
            }
        }
        func tree(_ nodes: [ImportedNode], parent: String?) {
            var position = 0
            for node in nodes {
                switch node {
                case .tab(let tab):
                    guard HistoryStore.isRecorded(tab.url) else { continue }
                    tabs.append(record(tab, .pinned, position, folder: parent))
                case .folder(let title, let children):
                    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    let folder = FolderRecord(
                        profileID: profileID, parentID: parent, title: trimmed.isEmpty ? Self.untitledFolder : trimmed,
                        position: position
                    )
                    folders.append(folder)
                    tree(children, parent: folder.id)
                }
                position += 1
            }
        }
        flat(imported.favorites, .favorite)
        tree(imported.pinned, parent: nil)
        flat(imported.today, .today)
        return (tabs, folders)
    }
}
