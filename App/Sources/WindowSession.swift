import AppKit
import SwiftUI
import UsunCore

/// One window's profiles. Each profile the window has shown has its own WindowState (its
/// tabs), created on the first switch to it; profiles in the background keep their tabs
/// running, as Usun Terminal's sessions do. The main window (`isSaved`) saves every
/// profile's tabs and remembers which profile it shows; extra windows show the same
/// Favorites, Pinned and folders (`SidebarSync`), and don't save their Today tabs.
/// The main window also prepares the profiles beside the shown one a moment after each
/// switch (their state, and the page they will show), so switching to them is instant;
/// a prepared profile that is no longer beside the shown one, and was never shown, is let go.
final class WindowSession: ObservableObject {
    let profiles: ProfileManager
    let isSaved: Bool

    @Published private(set) var current: WindowState
    /// Every profile the window holds (shown, or prepared); the sidebar keeps one view each.
    @Published private(set) var states: [String: WindowState] = [:]
    /// Profiles prepared in the background and not shown yet.
    private var prepared: Set<String> = []
    private var prepareWork: DispatchWorkItem?
    /// How long after a switch (or launch) the neighbours are prepared, so it never competes
    /// with the switch itself.
    static let prepareDelay: TimeInterval = 1.0

    /// An incognito window: nothing it does is saved.
    var isIncognito: Bool { profiles.isIncognito }

    /// The shown profile changed: the window rebinds to `current`.
    var onSwitch: ((WindowState) -> Void)?
    /// A profile's saved tabs couldn't be read (message, detail).
    private let onWarning: ((String, String) -> Void)?

    /// nil if the profile's Chromium context can't be created.
    init?(
        profiles: ProfileManager,
        isSaved: Bool,
        profileID: String,
        onWarning: ((String, String) -> Void)? = nil
    ) {
        guard let first = Self.makeState(
            profileID: profileID, profiles: profiles, isSaved: isSaved, onWarning: onWarning
        ) else { return nil }
        self.profiles = profiles
        self.isSaved = isSaved
        self.onWarning = onWarning
        current = first
        states[profileID] = first
        first.isShownInWindow = true
    }

    /// The shown profile's current record (name, icon and color change while it's shown),
    /// with a theme being edited, as drawn.
    var currentProfile: ProfileRecord {
        profiles.displayedProfile(current.profileRecord.id) ?? current.profileRecord
    }

    /// Every tab of every profile in this window (to close them with the window).
    var allModels: [TabViewModel] {
        states.values.flatMap { Array($0.models.values) }
    }

    /// Shows the first profile once the window is bound: its restored tabs, or `startURL`
    /// (smoke tests), or one new tab ready for typing.
    func showFirstProfile(startURL: URL? = nil) {
        activate(current, startURL: startURL)
        scheduleNeighbours()
    }

    /// Shows a tab another window handed over, instead of a new one.
    func showFirstProfile(moving model: TabViewModel) {
        current.showInitialTab()
        current.receive(model)
        current.startArchiving()
        scheduleNeighbours()
    }

    /// Shows `profileID`'s tabs. The first time, its state is created (restored in the main
    /// window). With `tab` (one of that profile's tabs, chosen in the command bar), that tab
    /// is selected if the window has it, or its URL opens as a new tab, before anything
    /// else (no blank tab, and the archiver can't take it). Returns false if the profile's
    /// context can't be created. `requestsCommandBar` is false when the user didn't ask
    /// for this profile (a deleted profile's windows): an empty profile then gets its blank
    /// tab without the command bar.
    @discardableResult
    func switchTo(_ profileID: String, showing tab: TabRecord? = nil, requestsCommandBar: Bool = true) -> Bool {
        let previous = current
        guard profileID != previous.profileRecord.id, !previous.isShuttingDown else { return true }
        var created = false
        let next: WindowState
        if let existing = states[profileID] {
            next = existing
            // Prepared in the background: shown now for the first time.
            created = prepared.remove(profileID) != nil
        } else {
            guard let made = Self.makeState(
                profileID: profileID, profiles: profiles, isSaved: isSaved, onWarning: onWarning
            ) else { return false }
            states[profileID] = made
            next = made
            created = true
        }
        previous.cancelPendingPane()
        previous.didHide()
        next.isShownInWindow = true
        next.sidebarVisible = previous.sidebarVisible
        current = next
        onSwitch?(next)
        if created {
            activate(next, showing: tab, requestsCommandBar: requestsCommandBar)
        } else if let tab {
            show(tab, in: next)
        } else if let id = next.selectedID, next.selected?.isLoaded == false {
            next.select(id)  // its page slept while the profile wasn't shown
        }
        if isSaved {
            profiles.rememberCurrentProfile(profileID)
        }
        scheduleNeighbours()
        return true
    }

    /// Whether `id` was prepared in the background and not shown yet.
    func isPrepared(_ id: String) -> Bool { prepared.contains(id) }

    /// The profile `offset` places from the shown one, wrapping (nil with one profile).
    func profileID(offset: Int) -> String? {
        let ids = profiles.profiles.map(\.id)
        guard ids.count > 1, let index = ids.firstIndex(of: current.profileRecord.id) else { return nil }
        return ids[((index + offset) % ids.count + ids.count) % ids.count]
    }

    /// The profile was deleted: its tabs close without saving. If it was shown, the window
    /// first switches to another profile, trying each in turn (those it already shows in
    /// the background first, as they can't fail). Returns false if it was shown and no
    /// other profile could be shown: the window is left on a dead state and must close.
    func removeProfile(_ id: String) -> Bool {
        var stillShowsAProfile = true
        if current.profileRecord.id == id {
            let others = profiles.profiles.map(\.id).filter { $0 != id }
            let ordered = others.filter { states[$0] != nil } + others.filter { states[$0] == nil }
            stillShowsAProfile = ordered.contains { switchTo($0, requestsCommandBar: false) }
        }
        prepared.remove(id)
        states.removeValue(forKey: id)?.discard()
        return stillShowsAProfile
    }

    /// Saves every profile's tabs and freezes them (window closing or app quitting).
    func shutDown() {
        prepareWork?.cancel()
        prepareWork = nil
        for state in states.values {
            state.shutDown()
        }
    }

    // MARK: Private

    /// Prepares the shown profile's neighbours a moment from now (main window only).
    private func scheduleNeighbours() {
        guard isSaved else { return }
        prepareWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.prepareNeighbours() }
        prepareWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.prepareDelay, execute: work)
    }

    /// Makes the state of each profile beside the shown one and loads the page it will
    /// show; lets go of prepared profiles that are no longer beside it.
    private func prepareNeighbours() {
        prepareWork = nil
        guard !current.isShuttingDown else { return }
        let wanted = Set([-1, 1].compactMap { profileID(offset: $0) })
        for id in prepared where !wanted.contains(id) {
            prepared.remove(id)
            states.removeValue(forKey: id)?.discard()
        }
        for id in wanted where states[id] == nil {
            guard let made = Self.makeState(
                profileID: id, profiles: profiles, isSaved: isSaved, onWarning: onWarning
            ) else { continue }
            states[id] = made
            prepared.insert(id)
            made.preloadInitialTab()
        }
    }

    private func activate(
        _ state: WindowState, startURL: URL? = nil, showing tab: TabRecord? = nil, requestsCommandBar: Bool = true
    ) {
        state.showInitialTab()
        if let tab {
            show(tab, in: state)
        } else if let startURL {
            state.newTab(url: startURL)
        } else if state.list.isEmpty || !isSaved {
            state.newTabForTyping(requestsCommandBar: requestsCommandBar)
        }
        state.startArchiving()
    }

    /// Selects `tab` if `state` has it, or opens its URL as a new tab.
    private func show(_ tab: TabRecord, in state: WindowState) {
        if state.model(tab.id) != nil {
            state.select(tab.id)
        } else if let url = URL(string: tab.url) {
            state.newTab(url: url)
        }
    }

    private static func makeState(
        profileID: String,
        profiles: ProfileManager,
        isSaved: Bool,
        onWarning: ((String, String) -> Void)?
    ) -> WindowState? {
        guard let record = profiles.profile(profileID), let context = profiles.context(for: profileID) else {
            return nil
        }
        guard isSaved else {
            var shared: SharedSidebar?
            do {
                shared = try profiles.sidebars.shared(profileID: profileID)
            } catch {
                NSLog("Usun: could not read the saved links of %@: %@", profileID, "\(error)")
            }
            return WindowState(profileRecord: record, profile: context, store: nil,
                               sidebars: shared == nil ? nil : profiles.sidebars,
                               // Incognito windows record neither, not even in memory.
                               history: profiles.isIncognito ? nil : profiles.store.history,
                               bookmarks: profiles.isIncognito ? nil : profiles.store.bookmarks,
                               favicons: profiles.favicons, restoredTabs: shared?.tabs ?? [],
                               restoredFolders: shared?.folders ?? [], restoredSplits: shared?.splits ?? [])
        }
        let store = profiles.store
        do {
            let restored = try store.openTabs(profileID: profileID)
            let folders = try store.folders(profileID: profileID)
            let splits = try store.splits(profileID: profileID)
            // Only a preference: a failed read just selects the first tab.
            let selected = (try? store.setting(SettingKey.selectedTab(profileID: profileID))) ?? nil
            return WindowState(
                profileRecord: record, profile: context, store: store, sidebars: profiles.sidebars,
                history: profiles.store.history, bookmarks: profiles.store.bookmarks,
                favicons: profiles.favicons, restoredTabs: restored, restoredFolders: folders, restoredSplits: splits,
                selectedID: selected
            )
        } catch {
            // Never overwrite a session we couldn't read: this profile's tabs aren't saved now.
            NSLog("Usun: could not read the saved tabs of %@: %@", profileID, "\(error)")
            onWarning?(
                "The saved tabs of “\(record.name)” could not be read; they are left untouched",
                "Tabs you open in this profile won't be saved.\n\(error)"
            )
            return WindowState(profileRecord: record, profile: context, store: nil,
                               history: profiles.store.history, bookmarks: profiles.store.bookmarks,
                               favicons: profiles.favicons)
        }
    }
}
