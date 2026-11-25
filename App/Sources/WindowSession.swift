import AppKit
import SwiftUI
import UsunCore

/// One window's profiles. Each profile the window has shown has its own WindowState (its
/// tabs), created on the first switch to it; profiles in the background keep their tabs
/// running, as Usun Terminal's sessions do. The main window (`isSaved`) saves every
/// profile's tabs and remembers which profile it shows; extra windows save nothing.
final class WindowSession: ObservableObject {
    let profiles: ProfileManager
    let resolver: AddressResolver
    let isSaved: Bool

    @Published private(set) var current: WindowState
    /// Where the next profile's sidebar slides in from (trailing: a later profile).
    @Published private(set) var slideEdge: Edge = .trailing
    private(set) var states: [String: WindowState] = [:]

    /// The shown profile changed: the window rebinds to `current`.
    var onSwitch: ((WindowState) -> Void)?
    /// A profile's saved tabs couldn't be read (message, detail).
    private let onWarning: ((String, String) -> Void)?

    /// nil if the profile's Chromium context can't be created.
    init?(
        profiles: ProfileManager,
        resolver: AddressResolver,
        isSaved: Bool,
        profileID: String,
        onWarning: ((String, String) -> Void)? = nil
    ) {
        guard let first = Self.makeState(
            profileID: profileID, profiles: profiles, resolver: resolver, isSaved: isSaved, onWarning: onWarning
        ) else { return nil }
        self.profiles = profiles
        self.resolver = resolver
        self.isSaved = isSaved
        self.onWarning = onWarning
        current = first
        states[profileID] = first
    }

    /// The shown profile's current record (name, icon and color change while it's shown).
    var currentProfile: ProfileRecord {
        profiles.profile(current.profileRecord.id) ?? current.profileRecord
    }

    /// Every tab of every profile in this window (to close them with the window).
    var allModels: [TabViewModel] {
        states.values.flatMap { Array($0.models.values) }
    }

    /// Shows the first profile once the window is bound: its restored tabs, or `startURL`
    /// (smoke tests), or one new tab ready for typing.
    func showFirstProfile(startURL: URL? = nil) {
        activate(current, startURL: startURL)
    }

    /// Shows `profileID`'s tabs. The first time, its state is created (restored in the main
    /// window). Returns false if the profile's context can't be created.
    @discardableResult
    func switchTo(_ profileID: String) -> Bool {
        let previous = current
        guard profileID != previous.profileRecord.id, !previous.isShuttingDown else { return true }
        var created = false
        let next: WindowState
        if let existing = states[profileID] {
            next = existing
        } else {
            guard let made = Self.makeState(
                profileID: profileID, profiles: profiles, resolver: resolver, isSaved: isSaved, onWarning: onWarning
            ) else { return false }
            states[profileID] = made
            next = made
            created = true
        }
        let order = profiles.profiles.map(\.id)
        let from = order.firstIndex(of: previous.profileRecord.id) ?? 0
        let to = order.firstIndex(of: profileID) ?? 0
        slideEdge = to >= from ? .trailing : .leading
        next.sidebarVisible = previous.sidebarVisible
        current = next
        onSwitch?(next)
        if created {
            activate(next)
        }
        if isSaved {
            profiles.rememberCurrentProfile(profileID)
        }
        return true
    }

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
            stillShowsAProfile = ordered.contains { switchTo($0) }
        }
        states.removeValue(forKey: id)?.discard()
        return stillShowsAProfile
    }

    /// Saves every profile's tabs and freezes them (window closing or app quitting).
    func shutDown() {
        for state in states.values {
            state.shutDown()
        }
    }

    // MARK: Private

    private func activate(_ state: WindowState, startURL: URL? = nil) {
        state.showInitialTab()
        if let startURL {
            state.newTab(url: startURL)
        } else if state.list.isEmpty {
            state.newTabForTyping()
        }
        state.startArchiving()
    }

    private static func makeState(
        profileID: String,
        profiles: ProfileManager,
        resolver: AddressResolver,
        isSaved: Bool,
        onWarning: ((String, String) -> Void)?
    ) -> WindowState? {
        guard let record = profiles.profile(profileID), let context = profiles.context(for: profileID) else {
            return nil
        }
        guard isSaved else {
            return WindowState(profileRecord: record, profile: context, store: nil, resolver: resolver)
        }
        let store = profiles.store
        do {
            let restored = try store.openTabs(profileID: profileID)
            // Only a preference: a failed read just selects the first tab.
            let selected = (try? store.setting(SettingKey.selectedTab(profileID: profileID))) ?? nil
            return WindowState(
                profileRecord: record, profile: context, store: store, resolver: resolver,
                restoredTabs: restored, selectedID: selected
            )
        } catch {
            // Never overwrite a session we couldn't read: this profile's tabs aren't saved now.
            NSLog("Usun: could not read the saved tabs of %@: %@", profileID, "\(error)")
            onWarning?(
                "The saved tabs of “\(record.name)” could not be read; they are left untouched",
                "Tabs you open in this profile won't be saved.\n\(error)"
            )
            return WindowState(profileRecord: record, profile: context, store: nil, resolver: resolver)
        }
    }
}
