import SwiftUI
import UsunCore

/// The window frame: vibrancy under the shown profile's theme colour and grain; during
/// a profile slide the colour blends toward the profile coming in.
struct SessionBackground: View {
    @ObservedObject var slide: ProfileSlide

    var body: some View {
        ThemeBackground(slide: slide)
            // The frame around the page card works as a title bar (drag, double-click).
            .overlay(TitlebarArea())
    }
}

/// A window's sidebar: the navigation buttons in the traffic lights' row, then the
/// profile's tabs above the row of profile icons, straight on the window's themed frame
/// (as in Arc). On a profile switch the tabs slide sideways with the neighbour's sidebar
/// beside them (ProfileSlide). While the sidebar is hidden it slides out over the page,
/// so then it draws the theme colour itself, opaque.
/// Every text and fill colour comes from the `themePalette` environment value: the
/// shown profile's for its tabs, each neighbour's for its sliding copy, and the blend
/// of the two for the bars that don't slide.
struct SessionSidebar: View {
    @ObservedObject var slide: ProfileSlide
    let profileMenu: ProfileMenuModel
    let onNewProfile: () -> Void
    @ObservedObject var creator: ProfileCreator
    let onCreateProfile: () -> Void
    var onDeleteEditedProfile: () -> Void = {}
    @ObservedObject var library: LibraryModel
    /// The sidebar is hidden (and may slide out over the page): it draws the theme colour
    /// itself, opaque. Set by the window controller; SwiftUI misses the change otherwise,
    /// the sidebar being off-screen when it happens.
    var opaque = false
    /// Off in full screen (NavRow). Set by the window controller too.
    var hasTrafficLights = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var session: WindowSession { slide.session }

    var body: some View {
        VStack(spacing: 0) {
            NavRow(state: session.current, hasTrafficLights: hasTrafficLights)
                .frame(height: Theme.titlebarRowHeight)
                .padding(.trailing, 2)
                .background(TitlebarArea())
            panel
        }
        .padding([.leading, .trailing, .bottom], Theme.contentInset)
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.themePalette, slide.blendedPalette)
        .background(SidebarBackdrop(opaque: opaque, slide: slide))
        .coordinateSpace(name: sidebarCoordinateSpace)
        .onPreferenceChange(SwipeExclusionKey.self) { slide.swipeExclusions = $0 }
    }

    /// The sliding tabs above the profile icons. Every profile the window holds keeps its
    /// live sidebar, built once: switching moves and shows sidebars instead of building the
    /// new one's rows (which took a frame of 30–40 ms and more). The shown one sits at the
    /// slide's position, a neighbour coming in slides beside it, the rest wait hidden. A
    /// neighbour the window doesn't hold yet slides in as a still copy (SidebarPeek).
    private var panel: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .topLeading) {
                    if !reduceMotion {
                        peek(.leading, x: (slide.position - 1) * width)
                        peek(.trailing, x: (slide.position + 1) * width)
                    }
                    ForEach(heldStates, id: \.profileRecord.id) { state in
                        liveSidebar(state, width: width)
                    }
                }
            }
            .clipped()

            PictureInPictureStack(session: session) { profileID, tabID in
                creator.close()
                if session.current.profileRecord.id != profileID { slide.show(profileID) }
                session.states[profileID]?.select(tabID)
            }
            .opacity(library.peeking ? 0 : 1)
            UpdateNotice { url in
                if session.isIncognito {
                    (NSApp.delegate as? AppDelegate)?.openInProfileWindow(url)
                } else {
                    _ = session.current.newTab(url: url)
                }
            }
                .opacity(library.peeking ? 0 : 1)
            MemoryFooter()
                .opacity(library.peeking ? 0 : 1)
            }
            // Hovering the Library button: the newest downloads over the tabs' foot, on the
            // theme colour that fades out at its top edge; the tabs above stay as they are.
            .overlay(alignment: .bottom) {
                if library.peeking {
                    RecentDownloadsPeek(onOpenLibrary: { library.open(.downloads) })
                        .onHover { library.hoverPeek($0) }
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: library.peeking)

            ProfileBar(
                profiles: session.profiles,
                currentID: session.current.profileRecord.id,
                emphasis: { emphasis(of: $0) },
                menu: profileMenu,
                onSelect: { creator.close(); slide.show($0) },
                onNew: onNewProfile,
                libraryOpen: library.isOpen,
                onLibrary: { creator.close(); library.endPeek(); library.toggle() },
                onLibraryHover: { library.hoverButton($0) }
            )
        }
        // Hidden under "Create a Profile" or the Library (tabs and footer alike): the panel
        // fills the sidebar, as in Arc. They stay built underneath. Only their opacity
        // animates: an animation over the whole sidebar also animated every row of every held
        // Profile to the Library's width, laying them all out each frame (bench-library).
        // Under the Library the tabs keep the sidebar's own width: laying out every held
        // Profile's rows at the Library's width (and back) cost the opening's first frames.
        .modifier(LibraryTabsWidth(libraryOpen: library.isOpen))
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Theme.spring) { $0.opacity(creator.isOpen || library.isOpen ? 0 : 1) }
        .allowsHitTesting(!creator.isOpen && !library.isOpen)
        .overlay {
            ZStack {
                if creator.isOpen {
                    CreateProfilePanel(creator: creator, onCreate: onCreateProfile, onDelete: onDeleteEditedProfile)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                // The Library is drawn above, in its own view (LibraryLayer).
            }
            .animation(Theme.spring, value: creator.isOpen)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous))
    }

    /// How lit `id`'s icon in the profile bar is (0 dim, 1 shown): it follows the slide, so
    /// the icon of a profile sliding in brightens as its sidebar comes in.
    private func emphasis(of id: String) -> Double {
        let incoming = [ProfileSlide.Side.leading, .trailing]
            .filter { slide.neighbour($0) == id }
            .map { slide.weight($0) }
            .max() ?? 0
        if id == session.current.profileRecord.id {
            return 1 - max(slide.weight(.leading), slide.weight(.trailing))
        }
        return incoming
    }

    /// The profiles the window holds a state for, in the profiles' order.
    /// Where hidden sidebars wait: past three of the widest sidebars.
    static let hiddenOffset = CGFloat(SidebarWidth.maximum) * 3

    private var heldStates: [WindowState] {
        session.profiles.profiles.compactMap { session.states[$0.id] }
    }

    /// Where `state`'s live sidebar is drawn: the shown one at the slide's position, a
    /// neighbour that has come in (`weight` > 0) beside it, nil for one that waits hidden.
    private func liveOffset(_ state: WindowState, width: CGFloat) -> CGFloat? {
        let id = state.profileRecord.id
        if state === session.current { return slide.position * width }
        guard !reduceMotion else { return nil }
        // With two profiles the same one is on both sides: it is where it has come in from.
        if slide.isOnScreen(.trailing), slide.neighbour(.trailing) == id { return (slide.position + 1) * width }
        if slide.isOnScreen(.leading), slide.neighbour(.leading) == id { return (slide.position - 1) * width }
        return nil
    }

    private func liveSidebar(_ state: WindowState, width: CGFloat) -> some View {
        let isCurrent = state === session.current
        let offset = liveOffset(state, width: width)
        let profile = session.profiles.displayedProfile(state.profileRecord.id) ?? state.profileRecord
        return SidebarView(state: state, profile: profile, profileMenu: profileMenu)
            .equatable()
            .modifier(HiddenSidebarWidth(isHidden: offset == nil))
            .environment(\.themePalette, profile.palette)
            // Hidden ones wait out of the panel, invisible and out of reach of the pointer, at
            // a place that doesn't follow the width: moving them at each step of a resize
            // moved every row's views too (bench-resize).
            .offset(x: offset ?? Self.hiddenOffset)
            .opacity(offset == nil ? 0 : 1)
            .allowsHitTesting(isCurrent)
            .accessibilityHidden(!isCurrent)
            // Only the shown sidebar's scrolling areas keep swipes from switching profile.
            .transformPreference(SwipeExclusionKey.self) { if !isCurrent { $0 = [] } }
            .zIndex(isCurrent ? 1 : 0)
    }

    /// A neighbour the window holds no state for: its still copy on `side`, `x` points from
    /// the shown one's place, drawn only while it can be seen.
    private func peek(_ side: ProfileSlide.Side, x: CGFloat) -> some View {
        ZStack {
            if let id = slide.neighbour(side), session.states[id] == nil, slide.isOnScreen(side) {
                let snapshot = slide.peek(id)
                SidebarPeek(snapshot: snapshot)
                    .environment(\.themePalette, snapshot.profile.palette)
                    .transition(.identity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .offset(x: x)
    }
}

/// The sidebar's own width, read here and not in SessionSidebar: its body (the Profile bar
/// with every Profile's button and popovers) would otherwise be computed again at each
/// step of dragging the sidebar's edge (bench-resize).
private struct LibraryTabsWidth: ViewModifier {
    let libraryOpen: Bool
    @ObservedObject private var widthSetting = SidebarWidthSetting.shared

    func body(content: Content) -> some View {
        // Under the Library the tabs keep the sidebar's own width (see SessionSidebar.panel).
        content.frame(width: libraryOpen ? max(0, widthSetting.width - 2 * Theme.contentInset) : nil,
                      alignment: .leading)
    }
}

/// While the sidebar's edge is dragged a hidden Profile's sidebar keeps the width it had
/// when the drag began, and takes the new one once it ends: fewer views to lay out at each
/// step (bench-resize). The panel is the sidebar less its insets.
private struct HiddenSidebarWidth: ViewModifier {
    let isHidden: Bool
    @ObservedObject private var widthSetting = SidebarWidthSetting.shared

    func body(content: Content) -> some View {
        content.frame(width: isHidden ? widthSetting.dragStartWidth.map { max(0, $0 - 2 * Theme.contentInset) } : nil)
    }
}

/// Under the sidebar: nothing while it is shown (the window's frame is under it), the
/// theme colour, opaque, while it is hidden and slides out over the page.
private struct SidebarBackdrop: View {
    let opaque: Bool
    @ObservedObject var slide: ProfileSlide

    var body: some View {
        if !opaque {
            Color.clear
        } else {
            SlideTint(slide: slide) { ThemeFill(palette: $0, opaque: true) }
                .ignoresSafeArea()
        }
    }
}

/// Profile icons at the bottom of the sidebar, all small and the same size: grey and dim;
/// the shown one in colour, lit as far as its sidebar has slid in. A soft background shows
/// only under the pointer (as in Arc).
/// Click to switch, right-click for the Profile menu; + opens the New menu (as in Arc):
/// Profile, Folder, Split, Tab.
struct ProfileBar: View {
    @ObservedObject var profiles: ProfileManager
    let currentID: String
    let emphasis: (String) -> Double
    let menu: ProfileMenuModel
    let onSelect: (String) -> Void
    let onNew: () -> Void
    var libraryOpen = false
    var onLibrary: () -> Void = {}
    var onLibraryHover: (Bool) -> Void = { _ in }

    @State private var hoveringNew = false
    @State private var showingNewMenu = false
    @Environment(\.themePalette) private var palette

    var body: some View {
        HStack(spacing: 4) {
            // As wide as the "+", so the icons sit in the middle of the sidebar.
            LibraryButton(isOpen: libraryOpen, action: onLibrary, onHover: onLibraryHover)
            // Centred while they fit; scrolling once there are too many.
            // An incognito window has no Profiles to switch to.
            if profiles.isIncognito {
                Spacer(minLength: 0)
            } else {
                ViewThatFits(in: .horizontal) {
                    profileIcons
                        .frame(maxWidth: .infinity)
                    ScrollView(.horizontal, showsIndicators: false) {
                        profileIcons
                    }
                }
                .excludedFromProfileSwipe()
            }
            Button { showingNewMenu.toggle() } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .medium))
                    // An × while the menu is open, as in Arc.
                    .rotationEffect(.degrees(showingNewMenu ? 45 : 0))
                    .animation(Theme.spring, value: showingNewMenu)
                    .frame(width: 24, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(hoveringNew ? palette.hover.color : .clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundColor(hoveringNew || showingNewMenu ? palette.primaryText.color : palette.secondaryText.color)
            .help(profiles.isIncognito ? "New Folder, Split or Tab" : "New Profile, Folder, Split or Tab")
            .onHover { hoveringNew = $0 }
            .popover(isPresented: $showingNewMenu, arrowEdge: .top) {
                newMenu
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    private var profileIcons: some View {
        HStack(spacing: 2) {
            ForEach(Array(profiles.profiles.enumerated()), id: \.element.id) { index, profile in
                ProfileButton(
                    profile: profile,
                    number: index + 1,
                    isCurrent: profile.id == currentID,
                    emphasis: emphasis(profile.id),
                    menu: menu,
                    onSelect: { onSelect(profile.id) }
                )
            }
        }
        .padding(.vertical, 2)
        .fixedSize()
    }

    private var newMenu: some View {
                NewItemMenu(items: [
                    (profiles.isIncognito ? [] : [
                        .init(title: "New Profile", symbol: "plus.square.on.square", shortcut: "⌥⌘N") { onNew() },
                    ]) + [
                        .init(title: "New Folder", symbol: "folder", shortcut: nil) { menu.newFolder(currentID) },
                    ],
                    [
                        .init(title: "New Split", symbol: "rectangle.split.2x1", shortcut: "⌘D") {
                            NSApp.sendAction(#selector(BrowserWindowController.usunSplitRight(_:)), to: nil, from: nil)
                        },
                        .init(title: "New Tab", symbol: "plus.square", shortcut: "⌘T") {
                            NSApp.sendAction(#selector(BrowserWindowController.usunNewTab(_:)), to: nil, from: nil)
                        },
                    ],
                ]) { action in
                    showingNewMenu = false
                    // After the popover has closed, so the window has the keyboard again.
                    DispatchQueue.main.async { action() }
                }
    }
}

/// The + button's menu: groups of rows (icon, title, shortcut) with a line between groups.
private struct NewItemMenu: View {
    struct Item: Identifiable {
        let id = UUID()
        let title: String
        let symbol: String
        let shortcut: String?
        let action: () -> Void
    }

    let items: [[Item]]
    let choose: (@escaping () -> Void) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, group in
                if index > 0 {
                    Divider().padding(.vertical, 5).padding(.horizontal, 8)
                }
                ForEach(group) { item in
                    NewItemRow(item: item) { choose(item.action) }
                }
            }
        }
        .padding(6)
        .frame(width: 230)
    }
}

private struct NewItemRow: View {
    let item: NewItemMenu.Item
    let onChoose: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onChoose) {
            HStack(spacing: 10) {
                Image(systemName: item.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 20)
                Text(item.title)
                    .font(Theme.ui(13.5, .medium))
                Spacer(minLength: 12)
                if let shortcut = item.shortcut {
                    Text(shortcut)
                        .font(Theme.ui(12))
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hovering ? Color.primary.opacity(0.1) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// One profile's icon: greyscale and dim, in colour as far as it is lit (`emphasis`). A
/// background under the pointer; shrinks a little while pressed.
private struct ProfileButton: View {
    let profile: ProfileRecord
    let number: Int
    let isCurrent: Bool
    let emphasis: Double
    @ObservedObject var menu: ProfileMenuModel
    let onSelect: () -> Void

    @State private var hovering = false
    @Environment(\.themePalette) private var palette

    var body: some View {
        Button(action: onSelect) {
            ProfileIconView(profile: profile, size: 12)
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hovering ? palette.hover.color : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(ProfileIconStyle(emphasis: emphasis, hovering: hovering))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .onHover { hovering = $0 }
        .pointingHandCursor()
        .help(number <= 9 ? "\(profile.name) (⌥⌘\(number))" : profile.name)
        .contextMenu {
            ProfileMenuItems(model: menu, profileID: profile.id, anchor: .profileBar)
        }
        .profilePopovers(menu, profileID: profile.id, at: .profileBar)
    }
}

private struct ProfileIconStyle: ButtonStyle {
    let emphasis: Double
    let hovering: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let lit = min(1, max(0, emphasis))
        let press: CGFloat = configuration.isPressed ? 0.9 : 1
        let scale: CGFloat = reduceMotion ? 1 : press
        configuration.label
            .grayscale(1 - lit)
            .opacity(0.38 + (hovering ? 0.27 : 0) * (1 - lit) + 0.62 * lit)
            .scaleEffect(scale)
            // The slide drives `emphasis` (and animates it while settling); only the
            // pointer's own effects get an animation of their own.
            .animation(reduceMotion ? Theme.crossFade : Theme.spring, value: press)
            .animation(Theme.crossFade, value: hovering)
            .animation(reduceMotion ? Theme.crossFade : nil, value: lit)
    }
}

// MARK: Swipe exclusions

/// The sidebar's coordinate space: the window controller hit-tests swipes in it.
let sidebarCoordinateSpace = "usun.sidebar"

/// Frames (in the sidebar's coordinate space) where a horizontal swipe belongs to the
/// view under it, not to profile switching.
struct SwipeExclusionKey: PreferenceKey {
    static let defaultValue: [CGRect] = []

    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    /// Keeps two-finger horizontal swipes over this view for the view (its own scrolling).
    func excludedFromProfileSwipe() -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(
                key: SwipeExclusionKey.self, value: [proxy.frame(in: .named(sidebarCoordinateSpace))]
            )
        })
    }
}

/// The Library over the sidebar's tabs (as in Arc), in its own hosting view: its changes
/// (opening, thumbnails arriving, download progress) update only this small view, not the
/// sidebar holding every Profile's tabs, whose every update SwiftUI follows by rebuilding
/// the keyboard loop of all its rows (bench-library).
struct LibraryLayer: View {
    @ObservedObject var slide: ProfileSlide
    @ObservedObject var library: LibraryModel

    var body: some View {
        ZStack {
            if library.isOpen {
                LibraryPanel(model: library)
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.themePalette, slide.blendedPalette)
        .animation(Theme.spring, value: library.isOpen)
        .clipShape(RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous))
    }
}
