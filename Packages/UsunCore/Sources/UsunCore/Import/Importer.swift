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
    /// next from ProfilePalette), then its tabs, bookmarks and history, each in its own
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

        // Only pages worth keeping (http, https, file), as everywhere else in the store.
        let tabs = imported.tabs.filter { HistoryStore.isRecorded($0.url) }
        do {
            var profileID = ""
            try store.database.transaction {
                profileID = try createProfile(named: summary.name, icon: imported.icon, color: imported.color)
                try store.replaceOpenTabs(profileID: profileID, with: records(of: tabs, profileID: profileID, at: date))
            }
            summary.profileID = profileID
            summary.tabs = tabs.count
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
    /// created earlier in this run too).
    private func createProfile(named name: String, icon: String?, color: String?) throws -> String {
        let existing = try store.profiles()
        let suggestion = ProfilePalette.suggestion(existing: existing)
        var id = ProfileRecord.newID()
        while existing.contains(where: { $0.id == id }) { id = ProfileRecord.newID() }
        try store.insertProfile(ProfileRecord(
            id: id, name: name,
            icon: icon.flatMap { $0.isEmpty ? nil : $0 } ?? suggestion.icon,
            color: color.flatMap { $0.isEmpty ? nil : $0 } ?? suggestion.color,
            position: (existing.map(\.position).max() ?? -1) + 1
        ))
        return id
    }

    /// Pinned tabs in order in Pinned, the others in order in Today.
    private func records(of tabs: [ImportedTab], profileID: String, at date: Date) -> [TabRecord] {
        var positions: [TabSection: Int] = [:]
        return tabs.map { tab in
            let section: TabSection = tab.isPinned ? .pinned : .today
            let position = positions[section, default: 0]
            positions[section] = position + 1
            return TabRecord(
                profileID: profileID, section: section, position: position, url: tab.url, title: tab.title,
                customTitle: tab.customTitle, lastActive: tab.lastActive ?? date, created: date
            )
        }
    }
}
