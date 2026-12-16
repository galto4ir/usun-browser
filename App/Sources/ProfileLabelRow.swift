import SwiftUI
import UsunCore

/// The small row above Pinned with the profile's icon and name in secondary text, as in
/// Arc. Under the pointer a "…" button shows the Profile menu; a right-click anywhere on
/// the row shows the same menu. Rename Profile… edits the name here, in place, and the
/// icon picker and theme editor open from here. Without `menu` (the sliding copy) it is
/// just a label.
struct ProfileLabelRow: View {
    let profile: ProfileRecord
    var menu: ProfileMenuModel?

    var body: some View {
        if let menu {
            InteractiveProfileLabelRow(profile: profile, menu: menu)
        } else {
            ProfileLabel(profile: profile) { EmptyView() }
        }
    }
}

private struct InteractiveProfileLabelRow: View {
    let profile: ProfileRecord
    @ObservedObject var menu: ProfileMenuModel

    @State private var hovering = false
    @Environment(\.themePalette) private var palette

    var body: some View {
        ProfileLabel(profile: profile, isRenaming: menu.renamingProfileID == profile.id, onFinishRename: { name in
            menu.finishRename(profile.id, name: name)
        }) {
            if hovering, menu.renamingProfileID != profile.id {
                Menu {
                    ProfileMenuItems(model: menu, profileID: profile.id, anchor: .labelRow)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(palette.secondaryText.color)
                        .frame(width: 22, height: 20)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Profile Menu")
            }
        }
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { menu.startRename(profile.id) }
        .contextMenu {
            ProfileMenuItems(model: menu, profileID: profile.id, anchor: .labelRow)
        }
        .profilePopovers(menu, profileID: profile.id, at: .labelRow)
    }
}

/// The icon and name (or the field editing the name), then `trailing`.
private struct ProfileLabel<Trailing: View>: View {
    let profile: ProfileRecord
    var isRenaming = false
    var onFinishRename: (String?) -> Void = { _ in }
    @ViewBuilder let trailing: () -> Trailing

    @Environment(\.themePalette) private var palette

    var body: some View {
        HStack(spacing: 6) {
            ProfileIconView(profile: profile, size: 12)
                .frame(width: 16)
            if isRenaming {
                InlineRenameField(initial: profile.name, placeholder: "Profile name", font: Theme.ui(13.5, .medium),
                                  onFinish: onFinishRename)
            } else {
                Text(profile.name)
                    .font(Theme.ui(13.5, .medium))
                    .foregroundColor(palette.secondaryText.color)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .contentShape(Rectangle())
    }
}
