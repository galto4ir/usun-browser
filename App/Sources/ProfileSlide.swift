import AppKit
import Combine
import SwiftUI
import UsunCore

/// How a window's sidebar moves between profiles. The shown profile's sidebar sits at
/// `position` (a fraction of the sidebar's width: 0 at rest, -1 fully out to the left),
/// with its neighbours' sidebars right beside it, and the theme colour blends toward
/// the neighbour coming in. A swipe drives `position` with the fingers. The profile (and
/// its page) switches the moment the switch is decided, as in Arc: on a click or shortcut,
/// or when the fingers lift past the threshold. Its sidebar then settles from where the
/// slide had got to, with the old profile's still copy sliding out beside it, and a swipe's
/// speed carries into the settle. With Reduce Motion on, nothing slides: the sidebar and
/// tint cross-fade.
final class ProfileSlide: ObservableObject {
    let session: WindowSession

    @Published private(set) var position: CGFloat = 0
    /// A profile further away than a neighbour, shown on `side` while sliding to it.
    @Published private(set) var target: (id: String, side: Side)?

    /// The side whose neighbour stays drawn while the sidebar settles (after a switch, the
    /// old profile sliding out; after a cancelled swipe, the neighbour sliding back). The
    /// views are laid out for the animation's end, where `weight` is already 0: without
    /// this, that sidebar would be hidden at once and fly off instead of sliding out.
    @Published private(set) var settling: Side?

    enum Side { case leading, trailing }

    /// Whether the neighbour on `side` is drawn: it has come in, or is sliding out.
    func isOnScreen(_ side: Side) -> Bool { weight(side) > 0 || settling == side }

    /// Frames where horizontal swipes belong to the view under them (SwipeExclusionKey).
    var swipeExclusions: [CGRect] = []

    /// Bumped by every new slide, so an older slide's completion does nothing.
    private var generation = 0
    /// The fingers' travel in the current swipe (points, right is positive).
    private var translation: CGFloat = 0
    private var peekCache: [String: SidebarPeek.Snapshot] = [:]
    /// A swipe's profile, sliding in: switched to once the slide ends.
    private var pendingSwitch: (id: String, side: Side)?
    private var sinks: [AnyCancellable] = []

    /// A swipe switches once the neighbour is this far in…
    static let commitFraction: CGFloat = 0.3
    /// …or the fingers leave faster than this (points per second) toward it.
    static let commitVelocity: CGFloat = 350
    /// The settle after a switch: quick and without overshoot.
    static let settleSpring = Spring(duration: 0.3, bounce: 0)

    init(session: WindowSession) {
        self.session = session
        // Views observe this object only: forward the session's and profiles' changes.
        sinks = [
            session.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() },
            session.profiles.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() },
        ]
    }

    private var width: CGFloat { SidebarWidthSetting.shared.width - 2 * Theme.contentInset }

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
                today: state.list.today, selectedID: state.selectionToShow,
                favicons: state.models.compactMapValues(\.favicon),
                splitRows: SidebarPeek.Snapshot.splitRows(state.list)
            )
        }
        if let cached = peekCache[id], cached.profile == profile { return cached }
        var snapshot = SidebarPeek.Snapshot(
            profile: profile, favorites: [], pinnedTree: [], today: [], selectedID: nil, favicons: [:]
        )
        let store = session.profiles.store
        let saved: TabList? = if session.isSaved {
            (try? store.openTabs(profileID: id)).map {
                TabList($0, folders: (try? store.folders(profileID: id)) ?? [], splits: (try? store.splits(profileID: id)) ?? [])
            }
        } else {
            // An extra window shows a profile's links, and none of its Today tabs.
            (try? session.profiles.sidebars.shared(profileID: id)).map { TabList().adopting($0) }
        }
        if let list = saved {
            snapshot.favorites = list.favorites
            snapshot.pinnedTree = list.pinnedTree
            snapshot.today = list.today
            snapshot.splitRows = SidebarPeek.Snapshot.splitRows(list)
            snapshot.selectedID = !session.isSaved ? nil : ((try? store.setting(SettingKey.selectedTab(profileID: id))) ?? nil)
                ?? list.all.first?.id
            let favicons = session.profiles.favicons
            for tab in list.all {
                if let data = favicons?.pngData(forURL: tab.url, profileID: id), let image = NSImage(data: data) {
                    snapshot.favicons[tab.id] = image
                }
            }
        }
        peekCache[id] = snapshot
        return snapshot
    }

    // MARK: Click, shortcuts, new profile

    /// Shows `id` at once and slides its sidebar in (or cross-fades with Reduce Motion).
    func show(_ id: String) {
        settleNow()
        guard id != currentID, session.profiles.profile(id) != nil else { return }
        if Theme.reduceMotion {
            withAnimation(Theme.crossFade) { _ = session.switchTo(id) }
            return
        }
        let order = session.profiles.profiles.map(\.id)
        let from = order.firstIndex(of: currentID) ?? 0
        let to = order.firstIndex(of: id) ?? 0
        switchAndSettle(to: id, side: to >= from ? .trailing : .leading)
    }

    // MARK: Swipe (SidebarSwipeTracker)

    func swipeBegan() {
        settleNow()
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
            slideThenSwitch(to: id, side: side, velocity: velocity)
        }
    }

    func swipeCancelled() {
        translation = 0
        guard position != 0 else { return }
        springBack()
    }

    /// The neighbour that had come in slides back out; it stays drawn until it is out.
    private func springBack() {
        generation += 1
        let slide = generation
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { settling = position < 0 ? .trailing : .leading }
        withAnimation(Theme.spring, completionCriteria: .logicallyComplete) {
            position = 0
        } completion: { [weak self] in
            guard let self, self.generation == slide else { return }
            withTransaction(instant) { self.settling = nil }
        }
    }

    // MARK: Private

    /// Switches to `id` now (its page shows at once), coming in from `side`, then settles
    /// its sidebar from where the slide had got to. The old profile becomes the still copy
    /// on the other side, exactly where its live sidebar was, so nothing jumps; `velocity`
    /// (points per second, right positive) is the fingers' speed at lift. If the profile
    /// can't be shown (its context failed), the shown one springs back.
    private func switchAndSettle(to id: String, side: Side, velocity: CGFloat = 0) {
        let previous = currentID
        let other: Side = side == .trailing ? .leading : .trailing
        var instant = Transaction()
        instant.disablesAnimations = true
        let switched = withTransaction(instant) { () -> Bool in
            guard session.switchTo(id) else { return false }
            target = nil
            if neighbour(other) != previous {
                target = (previous, other)
            }
            position += side == .trailing ? 1 : -1
            settling = other
            return true
        }
        guard switched else { return springBack() }
        generation += 1
        let slide = generation
        let distance = -position  // the change still to come, in sidebar widths
        guard abs(distance) > 0.001 else {
            withTransaction(instant) { position = 0; target = nil; settling = nil }
            return
        }
        // The spring's initial velocity is relative to the change still to come.
        let initial = Double(max(0, min(30, (velocity / width) / distance)))
        withAnimation(.interpolatingSpring(Self.settleSpring, initialVelocity: initial),
                      completionCriteria: .logicallyComplete) {
            position = 0
        } completion: { [weak self] in
            guard let self, self.generation == slide else { return }
            withTransaction(instant) { self.target = nil; self.settling = nil }
        }
    }

    /// Ends a settle still running: the shown profile's sidebar is at rest at once.
    /// After a swipe: the neighbour slides fully in first, while the main thread is free,
    /// and only then does the profile (and its page) switch. Switching costs the main
    /// thread tens of milliseconds (the page, Chromium's view); done at the lift, it froze
    /// the slide halfway. The switch is invisible at the end: the sidebar is already there.
    private func slideThenSwitch(to id: String, side: Side, velocity: CGFloat) {
        generation += 1
        let slide = generation
        let end: CGFloat = side == .trailing ? -1 : 1
        let distance = end - position
        pendingSwitch = (id, side)
        let initial = Double(max(0, min(30, (velocity / width) / distance)))
        withAnimation(.interpolatingSpring(Self.settleSpring, initialVelocity: initial),
                      completionCriteria: .logicallyComplete) {
            position = end
        } completion: { [weak self] in
            guard let self, self.generation == slide else { return }
            self.finishPendingSwitch()
        }
    }

    /// The slide of `slideThenSwitch` is over (or cut short): switch now, without motion.
    private func finishPendingSwitch() {
        guard let (id, _) = pendingSwitch else { return }
        pendingSwitch = nil
        var instant = Transaction()
        instant.disablesAnimations = true
        let switched = withTransaction(instant) { () -> Bool in
            guard session.switchTo(id) else { return false }
            // The new profile's sidebar is where the slide left it; the old one is out.
            position = 0
            target = nil
            settling = nil
            return true
        }
        if !switched { springBack() }
    }

    private func settleNow() {
        if pendingSwitch != nil {
            generation += 1
            return finishPendingSwitch()
        }
        guard position != 0 || target != nil || settling != nil else { return }
        generation += 1
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            position = 0
            target = nil
            settling = nil
        }
    }
}
