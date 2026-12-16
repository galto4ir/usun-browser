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
    /// The sidebar is hidden (and may slide out over the page): it draws the theme colour
    /// itself, opaque. Set by the window controller; SwiftUI misses the change otherwise,
    /// the sidebar being off-screen when it happens.
    var opaque = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var session: WindowSession { slide.session }

    var body: some View {
        VStack(spacing: 0) {
            NavRow(state: session.current)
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

            MemoryFooter()

            ProfileBar(
                profiles: session.profiles,
                currentID: session.current.profileRecord.id,
                emphasis: { emphasis(of: $0) },
                menu: profileMenu,
                onSelect: { slide.show($0) },
                onNew: onNewProfile
            )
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
            .environment(\.themePalette, profile.palette)
            // Hidden ones wait out of the panel, invisible and out of reach of the pointer.
            .offset(x: offset ?? width * 3)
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

/// Profile icons at the bottom of the sidebar: small, grey and dim; the shown one in colour
/// and a little larger (no pill, as in Arc), lit as far as its sidebar has slid in.
/// Click to switch, right-click for the Profile menu, + for a new profile.
struct ProfileBar: View {
    @ObservedObject var profiles: ProfileManager
    let currentID: String
    let emphasis: (String) -> Double
    let menu: ProfileMenuModel
    let onSelect: (String) -> Void
    let onNew: () -> Void

    @State private var hoveringNew = false
    @Environment(\.themePalette) private var palette

    var body: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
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
            }
            .excludedFromProfileSwipe()
            Button(action: onNew) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundColor(hoveringNew ? palette.primaryText.color : palette.secondaryText.color)
            .help("New Profile (⌘⇧N)")
            .onHover { hoveringNew = $0 }
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }
}

/// One profile's icon: greyscale and dim, in colour and larger as far as it is lit
/// (`emphasis`). Grows a little under the pointer and shrinks while pressed.
private struct ProfileButton: View {
    let profile: ProfileRecord
    let number: Int
    let isCurrent: Bool
    let emphasis: Double
    @ObservedObject var menu: ProfileMenuModel
    let onSelect: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: onSelect) {
            ProfileIconView(profile: profile, size: 15)
                .frame(width: 28, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(ProfileIconStyle(emphasis: emphasis, hovering: hovering))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .onHover { hovering = $0 }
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
        let hover: CGFloat = configuration.isPressed ? 0.88 : (hovering ? 1.1 : 1)
        let scale: CGFloat = reduceMotion ? 1 : hover * (1 + 0.18 * lit)
        configuration.label
            .grayscale(1 - lit)
            .opacity(0.38 + (hovering ? 0.27 : 0) * (1 - lit) + 0.62 * lit)
            .scaleEffect(scale)
            // The slide drives `emphasis` (and animates it while settling); only the
            // pointer's own effects get an animation of their own.
            .animation(reduceMotion ? Theme.crossFade : Theme.spring, value: hover)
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
