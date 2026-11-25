import SwiftUI
import UsunCore

/// The window frame, tinted with the shown profile's color (the tint fades on a switch).
struct SessionBackground: View {
    @ObservedObject var session: WindowSession
    @ObservedObject var profiles: ProfileManager

    var body: some View {
        ProfileBackground(accent: Color(profileHex: session.currentProfile.color))
            .animation(.easeInOut(duration: 0.3), value: session.currentProfile.color)
    }
}

/// A window's sidebar: the shown profile's tabs (sliding in from the side on a switch)
/// above the row of profile icons. It has its own tinted background so it can also slide
/// out over the page while the sidebar is hidden.
struct SessionSidebar: View {
    @ObservedObject var session: WindowSession
    @ObservedObject var profiles: ProfileManager
    let onNewProfile: () -> Void
    let onEditProfile: (String) -> Void
    let onDeleteProfile: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                SidebarView(
                    state: session.current,
                    profile: session.currentProfile,
                    onEditProfile: { onEditProfile(session.current.profileRecord.id) }
                )
                .id(session.current.profileRecord.id)
                .transition(.push(from: session.slideEdge))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            ProfileBar(
                profiles: profiles,
                currentID: session.current.profileRecord.id,
                onSelect: { id in
                    withAnimation(.easeInOut(duration: 0.25)) { _ = session.switchTo(id) }
                },
                onNew: onNewProfile,
                onEdit: onEditProfile,
                onDelete: onDeleteProfile
            )
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .background(ProfileBackground(accent: Color(profileHex: session.currentProfile.color)))
    }
}

/// Profile icons at the bottom of the sidebar, as in Usun Terminal: click to switch,
/// right-click to edit or delete, + for a new profile.
struct ProfileBar: View {
    @ObservedObject var profiles: ProfileManager
    let currentID: String
    let onSelect: (String) -> Void
    let onNew: () -> Void
    let onEdit: (String) -> Void
    let onDelete: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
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
            Button(action: onNew) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundColor(Theme.muted)
            .help("New Profile (⌘⇧N)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }
}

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
        let color = Color(profileHex: profile.color)
        Text(profile.icon)
            .font(.system(size: 15))
            .frame(width: 28, height: 28)
            .background(Circle().fill(color.opacity(isCurrent ? 0.30 : (hovering ? 0.18 : 0.10))))
            .overlay(Circle().stroke(color, lineWidth: isCurrent ? 1.5 : 0))
            .contentShape(Circle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: onSelect)
            .help(number <= 9 ? "\(profile.name) (⌥⌘\(number))" : profile.name)
            .contextMenu {
                Button("Edit Profile…", action: onEdit)
                Button("Delete Profile…", action: onDelete).disabled(!canDelete)
            }
    }
}
