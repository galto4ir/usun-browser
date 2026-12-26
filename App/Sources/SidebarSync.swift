import Foundation
import UsunCore

/// Keeps Favorites, Pinned and folders the same in every window of a profile. A window that
/// changes them tells the others at once (`changed`). The main window saves them with its
/// tabs; while it isn't open, or hasn't shown the profile yet, they are saved here, right
/// away, so it finds them when it reads the store.
final class SidebarSync {
    private struct Window {
        weak var state: WindowState?
    }

    private let store: BrowserStore
    private var windows: [Window] = []

    init(store: BrowserStore) {
        self.store = store
    }

    func add(_ state: WindowState) {
        windows.removeAll { $0.state == nil }
        windows.append(Window(state: state))
    }

    /// The windows' live states of a profile.
    private func states(_ profileID: String) -> [WindowState] {
        windows.compactMap(\.state).filter { $0.profileRecord.id == profileID && !$0.isShuttingDown }
    }

    private func mainState(_ profileID: String) -> WindowState? {
        states(profileID).first(where: \.isSaved)
    }

    /// What a new window starts with: another window's links as they are now, else the saved ones.
    func shared(profileID: String) throws -> SharedSidebar {
        if let state = mainState(profileID) ?? states(profileID).first { return state.list.shared }
        return try savedList(profileID).shared
    }

    /// `state`'s links changed: the other windows follow.
    func changed(_ state: WindowState) {
        let profileID = state.profileRecord.id
        let shared = state.list.shared
        for other in states(profileID) where other !== state {
            other.adopt(shared)
        }
        if mainState(profileID) == nil { save(shared, profileID: profileID) }
    }

    /// Archives links from a window that has no archive of its own (⌘N). False if it failed.
    func archive(_ ids: [String], profileID: String) -> Bool {
        if let main = mainState(profileID) {
            main.archive(ids)
            return !ids.contains { id in main.list.contains(id: id) }
        }
        do {
            var list = try savedList(profileID)
            let records = ids.compactMap { list.remove(id: $0) }
            try store.archive(records, keepingOpen: list.all, folders: list.folders, splits: list.splits,
                              profileID: profileID)
            return true
        } catch {
            NSLog("Usun: could not archive tabs: %@", "\(error)")
            return false
        }
    }

    /// The app quits: Today tabs moved to an extra window go back to the main window's, or
    /// to its saved tabs if it isn't open.
    func returnToMain(_ records: [TabRecord], profileID: String) {
        guard !records.isEmpty else { return }
        if let main = mainState(profileID) { return main.takeBack(records) }
        do {
            var list = try savedList(profileID)
            for record in records { list.add(record) }
            try store.replaceOpenTabs(profileID: profileID, with: list.all, folders: list.folders, splits: list.splits)
        } catch {
            NSLog("Usun: could not save the moved tabs: %@", "\(error)")
        }
    }

    private func savedList(_ profileID: String) throws -> TabList {
        TabList(try store.openTabs(profileID: profileID), folders: try store.folders(profileID: profileID),
                splits: try store.splits(profileID: profileID))
    }

    /// Saves the links; the main window's saved Today tabs stay as they are.
    private func save(_ shared: SharedSidebar, profileID: String) {
        do {
            let saved = try savedList(profileID)
            let list = saved.adopting(shared)
            guard list != saved else { return }
            for tab in shared.tabs where !saved.contains(id: tab.id) {
                try store.removeArchivedTab(id: tab.id, profileID: profileID)
            }
            try store.replaceOpenTabs(profileID: profileID, with: list.all, folders: list.folders, splits: list.splits)
        } catch {
            NSLog("Usun: could not save the sidebar's links: %@", "\(error)")
        }
    }
}
