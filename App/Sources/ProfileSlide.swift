import AppKit
import Combine
import SwiftUI
import UsunCore

/// How a window's sidebar moves between profiles. The shown profile's sidebar sits at
/// `position` (a fraction of the sidebar's width: 0 at rest, -1 fully out to the left),
/// with its neighbours' sidebars right beside it, and the theme colour blends toward
/// the neighbour coming in. A swipe drives `position` with the fingers; a click or shortcut
/// springs it. The profile switches once the neighbour has slid fully in, so the swap is
/// invisible. With Reduce Motion on, nothing slides: the sidebar and tint cross-fade.
final class ProfileSlide: ObservableObject {
    let session: WindowSession

    @Published private(set) var position: CGFloat = 0
    /// A profile further away than a neighbour, shown on `side` while sliding to it.
    @Published private(set) var target: (id: String, side: Side)?

    enum Side { case leading, trailing }

    /// Frames where horizontal swipes belong to the view under them (SwipeExclusionKey).
    var swipeExclusions: [CGRect] = []

    /// The profile being slid to; it is shown once the slide ends.
    private var pending: String?
    /// Bumped by every new slide, so an older slide's completion does nothing.
    private var generation = 0
    /// The fingers' travel in the current swipe (points, right is positive).
    private var translation: CGFloat = 0
    private var peekCache: [String: SidebarPeek.Snapshot] = [:]
    private var sinks: [AnyCancellable] = []

    /// A swipe switches once the neighbour is this far in…
    static let commitFraction: CGFloat = 0.3
    /// …or the fingers leave faster than this (points per second) toward it.
    static let commitVelocity: CGFloat = 350

    init(session: WindowSession) {
        self.session = session
        // Views observe this object only: forward the session's and profiles' changes.
        sinks = [
            session.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() },
            session.profiles.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() },
        ]
    }

    private var width: CGFloat { Theme.sidebarWidth - 2 * Theme.contentInset }

    // MARK: What is shown

    var currentID: String { session.current.profileRecord.id }

    /// The profile beside the shown one on `side` (nil with one profile).
    func neighbour(_ side: Side) -> String? {
        if let target, target.side == side { return target.id }
        return session.profileID(offset: side == .trailing ? 1 : -1)
    }

    /// How far the neighbour on `side` has come in (0…1): the weight of its tint.
    func weight(_ side: Side) -> Double {
        Double(min(1, max(0, side == .leading ? position : -position)))
    }

    /// The palette of `id` (nil: the shown profile).
    func palette(_ id: String?) -> ThemePalette {
        (id.flatMap { session.profiles.displayedProfile($0) } ?? session.currentProfile).palette
    }

    /// The shown profile's palette, blended toward the neighbour's as far as it has come
    /// in: the window frame and the bars that don't slide (navigation, profile icons).
    var blendedPalette: ThemePalette {
        let base = palette(nil)
        for side in [Side.leading, .trailing] {
            let weight = self.weight(side)
            if weight > 0, let id = neighbour(side) {
                return ThemePalette.mix(base, palette(id), weight)
            }
        }
        return base
    }

    /// A still picture of `id`'s sidebar for sliding: its live tabs if the window has
    /// shown it, else its saved tabs and folders, with their saved site icons (read once
    /// per slide).
    func peek(_ id: String) -> SidebarPeek.Snapshot {
        let profile = session.profiles.displayedProfile(id) ?? session.currentProfile
        if let state = session.states[id] {
            return SidebarPeek.Snapshot(
                profile: profile, favorites: state.list.favorites, pinnedTree: state.list.pinnedTree,
                today: state.list.today, selectedID: state.selectedID,
                favicons: state.models.compactMapValues(\.favicon),
                splitRows: SidebarPeek.Snapshot.splitRows(state.list)
            )
        }
        if let cached = peekCache[id], cached.profile == profile { return cached }
        var snapshot = SidebarPeek.Snapshot(
            profile: profile, favorites: [], pinnedTree: [], today: [], selectedID: nil, favicons: [:]
        )
        let store = session.profiles.store
        if session.isSaved, let tabs = try? store.openTabs(profileID: id) {
            let list = TabList(tabs, folders: (try? store.folders(profileID: id)) ?? [],
                           splits: (try? store.splits(profileID: id)) ?? [])
            snapshot.favorites = list.favorites
            snapshot.pinnedTree = list.pinnedTree
            snapshot.today = list.today
            snapshot.splitRows = SidebarPeek.Snapshot.splitRows(list)
            snapshot.selectedID = ((try? store.setting(SettingKey.selectedTab(profileID: id))) ?? nil)
                ?? list.all.first?.id
            let favicons = session.profiles.favicons
            for tab in list.all {
                if let data = favicons.pngData(forURL: tab.url, profileID: id), let image = NSImage(data: data) {
                    snapshot.favicons[tab.id] = image
                }
            }
        }
        peekCache[id] = snapshot
        return snapshot
    }

    // MARK: Click, shortcuts, new profile

    /// Slides to `id` (or cross-fades with Reduce Motion) and shows it.
    func show(_ id: String) {
        finishPending()
        guard id != currentID, session.profiles.profile(id) != nil else { return }
        if Theme.reduceMotion {
            withAnimation(Theme.crossFade) { _ = session.switchTo(id) }
            return
        }
        let order = session.profiles.profiles.map(\.id)
        let from = order.firstIndex(of: currentID) ?? 0
        let to = order.firstIndex(of: id) ?? 0
        let side: Side = to >= from ? .trailing : .leading
        if neighbour(side) != id {
            target = (id, side)
        }
        slide(to: id, side: side)
    }

    // MARK: Swipe (SidebarSwipeTracker)

    func swipeBegan() {
        finishPending()
        generation += 1
        translation = 0
        peekCache = [:]
    }

    /// The fingers have moved `distance` points since the swipe began (right positive).
    func swipeChanged(_ distance: CGFloat) {
        translation = distance
        guard !Theme.reduceMotion else { return }
        let side: Side = distance < 0 ? .trailing : .leading
        var fraction = distance / width
        if neighbour(side) == nil {
            fraction *= 0.15  // one profile: a little give, then it springs back
        }
        position = max(-1, min(1, fraction))
    }

    /// The fingers lifted, moving at `velocity` points per second (right positive).
    func swipeEnded(velocity: CGFloat) {
        let side: Side = translation < 0 ? .trailing : .leading
        let toward = side == .trailing ? -velocity : velocity
        let far = abs(translation) > Self.commitFraction * width
        let commit = (far && toward > -Self.commitVelocity) || (toward > Self.commitVelocity && abs(translation) > 8)
        guard commit, let id = neighbour(side) else { return swipeCancelled() }
        if Theme.reduceMotion {
            withAnimation(Theme.crossFade) { _ = session.switchTo(id) }
        } else {
            slide(to: id, side: side)
        }
    }

    func swipeCancelled() {
        translation = 0
        guard position != 0 else { return }
        withAnimation(Theme.spring) { position = 0 }
    }

    // MARK: Private

    /// Springs the neighbour on `side` fully in, then shows its profile.
    private func slide(to id: String, side: Side) {
        generation += 1
        let slide = generation
        pending = id
        withAnimation(Theme.spring, completionCriteria: .logicallyComplete) {
            position = side == .trailing ? -1 : 1
        } completion: { [weak self] in
            guard let self, self.generation == slide else { return }
            self.finishPending()
        }
    }

    /// Ends a slide now: the profile slid in becomes the shown one, at rest. If it can't
    /// be shown (its context failed), the shown profile springs back.
    private func finishPending() {
        guard let id = pending else { return }
        pending = nil
        var instant = Transaction()
        instant.disablesAnimations = true
        let switched = withTransaction(instant) { () -> Bool in
            let switched = session.switchTo(id)
            target = nil
            if switched { position = 0 }
            return switched
        }
        if !switched {
            withAnimation(Theme.spring) { position = 0 }
        }
    }
}
