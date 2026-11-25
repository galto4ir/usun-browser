import SwiftUI
import UsunCore

/// The window frame, tinted with the shown profile's color; during a profile slide the
/// tint blends toward the profile coming in.
struct SessionBackground: View {
    @ObservedObject var slide: ProfileSlide

    var body: some View {
        SlideTint(slide: slide, fadesBase: false) { ProfileBackground(accent: $0) }
    }
}

/// A window's sidebar: the navigation buttons in the traffic lights' row, then one
/// rounded translucent panel, tinted with the shown profile's
/// color and lightly grained, holding the profile's tabs above the row of profile icons.
/// On a profile switch the tabs slide sideways with the neighbour's sidebar beside them
/// (ProfileSlide). Under the panel lies the same tint as the window frame, so the
/// sidebar can also slide out over the page while it is hidden.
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
        .background(SlideTint(slide: slide, fadesBase: false) { ProfileBackground(accent: $0) })
        .coordinateSpace(name: sidebarCoordinateSpace)
        .onPreferenceChange(SwipeExclusionKey.self) { slide.swipeExclusions = $0 }
    }

    /// The rounded panel: the sliding tabs above the profile icons.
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
                        onEditProfile: { onEditProfile(session.current.profileRecord.id) }
                    )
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
        .background(SlideTint(slide: slide, fadesBase: true) { SidebarPanel(accent: $0) })
        .clipShape(RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous))
    }

    /// The neighbour's still sidebar on `side`, `x` points from the shown one's place.
    /// The frame that moves is always there, so a click's slide starts beside the panel;
    /// the picture inside is drawn only while it can be seen.
    private func peek(_ side: ProfileSlide.Side, x: CGFloat) -> some View {
        ZStack {
            if let id = slide.neighbour(side), slide.weight(side) > 0 {
                SidebarPeek(snapshot: slide.peek(id))
                    .transition(.identity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .offset(x: x)
    }
}

/// A tint layer in the shown profile's color, with the neighbours' colors over it as
/// far as they have slid in. `fadesBase` fades the base out as they come in (for
/// translucent layers, so a fully slid-in neighbour looks exactly like itself).
struct SlideTint<Layer: View>: View {
    @ObservedObject var slide: ProfileSlide
    let fadesBase: Bool
    @ViewBuilder let layer: (Color) -> Layer

    var body: some View {
        let leading = slide.weight(.leading)
        let trailing = slide.weight(.trailing)
        ZStack {
            // A new id on a switch: with Reduce Motion the switch is animated, and the old
            // tint cross-fades into the new one.
            layer(slide.color(nil))
                .opacity(fadesBase ? 1 - max(leading, trailing) : 1)
                .id(slide.currentID)
                .transition(.opacity)
            if let id = slide.neighbour(.leading) {
                layer(slide.color(id)).opacity(leading)
            }
            if let id = slide.neighbour(.trailing) {
                layer(slide.color(id)).opacity(trailing)
            }
        }
    }
}

/// The sidebar's panel surface: a light veil tinted with the profile color, fine grain
/// and a hairline edge.
struct SidebarPanel: View {
    let accent: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous)
        ZStack {
            shape.fill(Color.white.opacity(0.035))
            shape.fill(accent.opacity(0.07))
            GrainOverlay().clipShape(shape)
            shape.strokeBorder(Color.white.opacity(0.06), lineWidth: 1)
        }
    }
}

/// Profile icons at the bottom of the sidebar: small and monochrome, the shown one bright.
/// Click to switch, right-click to edit or delete, + for a new profile.
struct ProfileBar: View {
    @ObservedObject var profiles: ProfileManager
    let currentID: String
    let onSelect: (String) -> Void
    let onNew: () -> Void
    let onEdit: (String) -> Void
    let onDelete: (String) -> Void

    @State private var hoveringNew = false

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
            .foregroundColor(hoveringNew ? Theme.muted : Theme.muted.opacity(0.65))
            .help("New Profile (⌘⇧N)")
            .onHover { hoveringNew = $0 }
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }
}

/// One profile's icon: greyscale and dim unless it is the shown profile. Grows a little
/// under the pointer and shrinks while pressed.
private struct ProfileButton: View {
    let profile: ProfileRecord
    let number: Int
    let isCurrent: Bool
    let canDelete: Bool
    let onSelect: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: onSelect) {
            Text(profile.icon)
                .font(.system(size: 14))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(ProfileIconStyle(isCurrent: isCurrent, hovering: hovering))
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
