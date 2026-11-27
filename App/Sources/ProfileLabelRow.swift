import SwiftUI
import UsunCore

/// The small row above Pinned with the profile's icon and name in secondary text, as in
/// Arc. Under the pointer a "…" button shows the profile's menu; a right-click anywhere on
/// the row shows the same menu. Without `actions` (the sliding copy) it is just a label.
struct ProfileLabelRow: View {
    struct Actions {
        var canDelete: Bool
        var onEdit: () -> Void
        var onDelete: () -> Void
    }

    let profile: ProfileRecord
    var actions: Actions?

    @State private var hovering = false
    @Environment(\.themePalette) private var palette

    var body: some View {
        HStack(spacing: 6) {
            ProfileIconView(profile: profile, size: 12)
                .frame(width: 16)
            Text(profile.name)
                .font(Theme.ui(12, .medium))
                .foregroundColor(palette.secondaryText.color)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let actions, hovering {
                Menu {
                    menuItems(actions)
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
        .padding(.horizontal, 10)
        .frame(height: 26)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            if let actions { menuItems(actions) }
        }
    }

    @ViewBuilder
    private func menuItems(_ actions: Actions) -> some View {
        Button("Edit Profile… (⌘,)", action: actions.onEdit)
        Divider()
        Button("Delete Profile…", action: actions.onDelete)
            .disabled(!actions.canDelete)
    }
}
