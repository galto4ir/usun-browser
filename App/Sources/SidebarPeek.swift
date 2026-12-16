import AppKit
import SwiftUI
import UsunCore

/// A still copy of a profile's sidebar, laid out like SidebarView (favorites as tiles,
/// the profile label row, Pinned with its folders open or closed as saved, the divider,
/// New Tab, Today), that slides in beside the shown one during a profile switch. It takes
/// no input and focuses nothing.
struct SidebarPeek: View {
    struct Snapshot {
        var profile: ProfileRecord
        var favorites: [TabRecord]
        var pinnedTree: [PinnedNode]
        var today: [TabRecord]
        var selectedID: String?
        /// Icons by tab id (live, or saved for the tab's site).
        var favicons: [String: NSImage]
        /// Split rows by their lead's id: the split and its tabs in reading order.
        var splitRows: [String: (split: SplitRecord, tabs: [TabRecord])] = [:]

        /// Every split of `list`, keyed by its lead (the tab that is its row).
        static func splitRows(_ list: TabList) -> [String: (split: SplitRecord, tabs: [TabRecord])] {
            var rows: [String: (split: SplitRecord, tabs: [TabRecord])] = [:]
            for split in list.splits {
                guard let lead = list.slots.first(where: { $0.splitID == split.id }) else { continue }
                rows[lead.id] = (split, list.tabs(inSplit: split.id))
            }
            return rows
        }
    }

    let snapshot: Snapshot
    @Environment(\.themePalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Search or enter address")
                .font(Theme.ui(14))
                .foregroundColor(palette.secondaryText.color)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(palette.addressFill(hovering: false).color))

            VStack(spacing: 2) {
                if !snapshot.favorites.isEmpty {
                    FavoritesGrid(favorites: snapshot.favorites, selectedID: snapshot.selectedID, icons: snapshot.favicons)
                        .padding(.bottom, 8)
                }
                ProfileLabelRow(profile: snapshot.profile)
                ForEach(PinnedRow.rows(snapshot.pinnedTree, selectedID: selectedRowID)) { pinned in
                    switch pinned {
                    case .tab(let record, let depth): row(record).padding(.leading, PinnedRow.indent(depth))
                    case .folder(let folder, let depth): FolderRow(folder: folder, depth: depth)
                    case .empty(_, let depth): EmptyFolderRow(depth: depth)
                    }
                }
                TodayDivider(showsClear: !snapshot.today.isEmpty) {}
                NewTabLabel()
                ForEach(snapshot.today) { row($0) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .allowsHitTesting(false)
        // A sliding picture of the neighbour Profile's sidebar: nothing in it is real.
        .accessibilityHidden(true)
    }

    /// The row of the selected tab: its split's lead when it is in a split.
    private var selectedRowID: String? {
        guard let id = snapshot.selectedID else { return nil }
        return snapshot.splitRows.first { $0.value.split.layout.contains(id) }?.key ?? id
    }

    @ViewBuilder
    private func row(_ record: TabRecord) -> some View {
        if let entry = snapshot.splitRows[record.id] {
            let split = entry.split
            let isSelected = snapshot.selectedID.map(split.layout.contains) ?? false
            HStack(spacing: 2) {
                ForEach(entry.tabs) { tab in
                    SplitCellLabel(
                        icon: snapshot.favicons[tab.id], title: tab.displayTitle,
                        isFocused: split.focusedTabID == tab.id, showsFocus: isSelected
                    )
                }
            }
            .font(Theme.rowFont)
            .padding(3)
            .frame(height: Theme.tabRowHeight)
            .background { SplitRowBackground(isSelected: isSelected, hovering: false, selectionPill: nil) }
        } else {
            tabRow(record)
        }
    }

    private func tabRow(_ record: TabRecord) -> some View {
        HStack(spacing: 8) {
            Group {
                if let favicon = snapshot.favicons[record.id] {
                    Image(nsImage: favicon).resizable().interpolation(.high)
                } else {
                    Image(systemName: "globe").foregroundColor(palette.secondaryText.color)
                }
            }
            .frame(width: 16, height: 16)
            Text(record.displayTitle)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundColor(palette.primaryText.color)
            Spacer(minLength: 0)
        }
        .font(Theme.rowFont)
        .padding(.horizontal, 10)
        .frame(height: Theme.tabRowHeight)
        .background {
            if record.id == snapshot.selectedID {
                RoundedRectangle(cornerRadius: Theme.rowRadius).fill(palette.selection.color)
            }
        }
    }
}
