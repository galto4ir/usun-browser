import AppKit
import SwiftUI
import UsunCore

/// One pane of a split row: its icon and title. Used by the live row and the peek.
struct SplitCellLabel: View {
    let icon: NSImage?
    let title: String
    let isFocused: Bool
    let showsFocus: Bool
    @Environment(\.themePalette) private var palette

    var body: some View {
        HStack(spacing: 5) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable().interpolation(.high)
                } else {
                    Image(systemName: "globe").foregroundColor(palette.secondaryText.color)
                }
            }
            .frame(width: 16, height: 16)
            Text(title)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundColor(palette.primaryText.color)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            if showsFocus && isFocused {
                RoundedRectangle(cornerRadius: Theme.rowRadius - 2).fill(palette.selection.color)
            }
        }
    }
}

/// The row's background: the selection pill (shared with the tab rows, so it glides
/// between them) or the hover fill. Shared by the live row and the peek.
struct SplitRowBackground: View {
    let isSelected: Bool
    let hovering: Bool
    let selectionPill: Namespace.ID?
    @Environment(\.themePalette) private var palette

    var body: some View {
        if isSelected {
            let pill = RoundedRectangle(cornerRadius: Theme.rowRadius).fill(palette.selection.color.opacity(0.55))
            if let selectionPill {
                pill.matchedGeometryEffect(id: "selection", in: selectionPill)
            } else {
                pill
            }
        } else if hovering {
            RoundedRectangle(cornerRadius: Theme.rowRadius).fill(palette.hover.color)
        }
    }
}

/// A split in the sidebar (spec 2026-12-15 §4.4): one row, a cell per pane in reading
/// order. A click on a cell shows the split with that pane focused.
struct SplitRow: View {
    struct Actions {
        var onSelect: (String) -> Void
        var onRemoveFromSplit: (String) -> Void
        var onSeparate: () -> Void
        var onCloseSplit: () -> Void
        /// nil: Pinned's top level.
        var onMoveToFolder: (String?) -> Void
    }

    let split: SplitRecord
    /// The split's tabs in reading order, with their live models.
    let models: [TabViewModel]
    let isSelected: Bool
    /// The folder the split's row is in (nil: none).
    let folderID: String?
    let isPinned: Bool
    let folders: [TabRowView.FolderChoice]
    let actions: Actions
    let selectionPill: Namespace.ID?

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(models, id: \.id) { model in
                let isFocused = split.focusedTabID == model.id
                Cell(model: model, isFocused: isFocused, showsFocus: isSelected)
                    .contentShape(Rectangle())
                    .onTapGesture { actions.onSelect(model.id) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(model.displayTitle)
                    .accessibilityAddTraits(isSelected && isFocused ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { actions.onSelect(model.id) }
                    .contextMenu {
                        Button("Remove from Split") { actions.onRemoveFromSplit(model.id) }
                        Button("Copy Link") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(model.url, forType: .string)
                        }
                        KeepAwakeToggle(tabID: model.id)
                        Divider()
                        rowMenuItems
                    }
            }
        }
        .font(Theme.rowFont)
        .padding(3)
        .frame(height: Theme.tabRowHeight)
        .background { SplitRowBackground(isSelected: isSelected, hovering: hovering, selectionPill: selectionPill) }
        // The padding and the gaps between cells belong to the row (its menu, hover, drag).
        .contentShape(Rectangle())
        .contextMenu { rowMenuItems }
        .onHover { hovering = $0 }
        .help(models.map(\.displayTitle).joined(separator: " | "))
    }

    /// The row's menu (spec §4.4); a cell's menu ends with it too.
    @ViewBuilder
    private var rowMenuItems: some View {
        Button("Separate Tabs", action: actions.onSeparate)
        SwiftUI.Menu("Move to Folder") {
            Button("Pinned") { actions.onMoveToFolder(nil) }
                .disabled(isPinned && folderID == nil)
            ForEach(folders) { choice in
                Button(String(repeating: "    ", count: choice.depth) + choice.title) { actions.onMoveToFolder(choice.id) }
                    .disabled(choice.id == folderID)
            }
        }
        Divider()
        Button("Close Split", action: actions.onCloseSplit)
    }

    private struct Cell: View {
        @ObservedObject var model: TabViewModel
        let isFocused: Bool
        let showsFocus: Bool

        var body: some View {
            SplitCellLabel(icon: model.favicon, title: model.displayTitle, isFocused: isFocused, showsFocus: showsFocus)
        }
    }
}
