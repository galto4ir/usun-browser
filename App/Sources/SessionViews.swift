import SwiftUI
import UsunCore

/// The window frame: vibrancy under the shown profile's theme colour and grain; during
/// a profile slide the colour blends toward the profile coming in.
struct SessionBackground: View {
    @ObservedObject var slide: ProfileSlide

    var body: some View {
        ThemeBackground(slide: slide)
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
    let onNewProfile: () -> Void
    let onEditProfile: (String) -> Void
    let onDeleteProfile: (String) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var session: WindowSession { slide.session }

    var body: some View {
        VStack(spacing: 0) {
            NavRow(state: session.current)
                .frame(height: Theme.titlebarRowHeight)
                .padding(.trailing, 2)
            panel
        }
        .padding([.leading, .trailing, .bottom], Theme.contentInset)
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.themePalette, slide.blendedPalette)
        .background(SidebarBackdrop(state: session.current, slide: slide))
        .coordinateSpace(name: sidebarCoordinateSpace)
        .onPreferenceChange(SwipeExclusionKey.self) { slide.swipeExclusions = $0 }
    }

    /// The sliding tabs above the profile icons.
    private var panel: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .topLeading) {
                    if !reduceMotion {
                        peek(.leading, x: (slide.position - 1) * width)
                        peek(.trailing, x: (slide.position + 1) * width)
                    }
                    SidebarView(
                        state: session.current,
                        profile: session.currentProfile,
                        canDeleteProfile: session.profiles.profiles.count > 1,
                        onEditProfile: { onEditProfile(session.current.profileRecord.id) },
                        onDeleteProfile: { onDeleteProfile(session.current.profileRecord.id) }
                    )
                    .environment(\.themePalette, session.currentProfile.palette)
                    .id(session.current.profileRecord.id)
                    .transition(reduceMotion ? .opacity : .identity)
                    .offset(x: slide.position * width)
                }
            }
            .clipped()

            ProfileBar(
                profiles: session.profiles,
                currentID: session.current.profileRecord.id,
                onSelect: { slide.show($0) },
                onNew: onNewProfile,
                onEdit: onEditProfile,
                onDelete: onDeleteProfile
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous))
    }

    /// The neighbour's still sidebar on `side`, `x` points from the shown one's place.
    /// The frame that moves is always there, so a click's slide starts beside the panel;
    /// the picture inside is drawn only while it can be seen.
    private func peek(_ side: ProfileSlide.Side, x: CGFloat) -> some View {
        ZStack {
            if let id = slide.neighbour(side), slide.weight(side) > 0 {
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
    @ObservedObject var state: WindowState
    @ObservedObject var slide: ProfileSlide

    var body: some View {
        if state.sidebarVisible {
            Color.clear
        } else {
            SlideTint(slide: slide) { ThemeFill(palette: $0, opaque: true) }
                .ignoresSafeArea()
        }
    }
}

/// Profile icons at the bottom of the sidebar: small and dim, the shown one bright in a pill.
/// Click to switch, right-click to edit or delete, + for a new profile.
struct ProfileBar: View {
    @ObservedObject var profiles: ProfileManager
    let currentID: String
    let onSelect: (String) -> Void
    let onNew: () -> Void
    let onEdit: (String) -> Void
    let onDelete: (String) -> Void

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
                            canDelete: profiles.profiles.count > 1,
                            onSelect: { onSelect(profile.id) },
                            onEdit: { onEdit(profile.id) },
                            onDelete: { onDelete(profile.id) }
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

/// One profile's icon: greyscale and dim unless it is the shown profile, which sits in
/// the selection pill. Grows a little under the pointer and shrinks while pressed.
private struct ProfileButton: View {
    let profile: ProfileRecord
    let number: Int
    let isCurrent: Bool
    let canDelete: Bool
    let onSelect: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false
    @Environment(\.themePalette) private var palette

    var body: some View {
        Button(action: onSelect) {
            ProfileIconView(profile: profile, size: 15)
                .frame(width: 28, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(ProfileIconStyle(isCurrent: isCurrent, hovering: hovering))
        .background {
            if isCurrent {
                RoundedRectangle(cornerRadius: 8).fill(palette.selection.color)
            }
        }
        .onHover { hovering = $0 }
        .help(number <= 9 ? "\(profile.name) (⌥⌘\(number))" : profile.name)
        .contextMenu {
            Button("Edit Profile…", action: onEdit)
            Button("Delete Profile…", action: onDelete).disabled(!canDelete)
        }
    }
}

private struct ProfileIconStyle: ButtonStyle {
    let isCurrent: Bool
    let hovering: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let scale: CGFloat = reduceMotion ? 1 : (configuration.isPressed ? 0.88 : (hovering ? 1.12 : 1))
        configuration.label
            .grayscale(isCurrent ? 0 : 1)
            .opacity(isCurrent ? 1 : (hovering ? 0.65 : 0.38))
            .scaleEffect(scale)
            .animation(reduceMotion ? Theme.crossFade : Theme.spring, value: scale)
            .animation(Theme.crossFade, value: isCurrent)
            .animation(Theme.crossFade, value: hovering)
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
