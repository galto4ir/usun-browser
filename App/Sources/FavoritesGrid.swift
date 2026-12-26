import AppKit
import SwiftUI
import UsunCore

/// The favorites under the address, as in Arc: rounded tiles, four to a row, each with
/// its site's icon in the middle. The selected one shows the selection pill. A favorite
/// is a real tab: a click selects it, and it never archives. The grid is not excluded
/// from profile swipes (it doesn't scroll sideways).
struct FavoritesGrid: View {
    let favorites: [TabRecord]
    let selectedID: String?
    /// The tab's live model (its icon and title), or nil (the sliding copy uses `icons`).
    var model: (String) -> TabViewModel? = { _ in nil }
    /// Icons by tab id, for tiles without a model (SidebarPeek).
    var icons: [String: NSImage] = [:]
    /// nil in the sliding copy of a sidebar, which takes no clicks.
    var onSelect: ((String) -> Void)?
    /// The tiles' menu and drag and drop (nil in the sliding copy).
    var actions: Actions?
    /// What the empty "+" tiles filling the last row do (nil in the sliding copy, whose
    /// tiles are drawn but take no clicks).
    var onAdd: (() -> Void)?
    var addHelp = "Add to Favorites"

    struct Actions {
        var onRemove: (String) -> Void
        /// Unloads the favorite (its browser closes; it stays in Favorites).
        var onClose: (String) -> Void
        var onDragStart: (String) -> Void
        var canMoveToNewWindow: (String) -> Bool
        var onMoveToNewWindow: (String) -> Void
        /// Drops before the tile with this id, or (nil) at the end of the grid.
        var dropDelegate: (String?) -> TabDropDelegate
        /// Where the drag over the sidebar would drop, for the line or the outline.
        var dropTarget: SidebarDropTarget?
    }

    /// Empty slots that fill the last row, as in Arc (none when it is full). With no
    /// favorites, a whole row of them, so the slots are always there to drop a tab into.
    private var emptySlots: Int {
        let columns = Theme.favoriteColumns
        if favorites.isEmpty { return columns }
        return (columns - favorites.count % columns) % columns
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 6), count: Theme.favoriteColumns)
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(favorites) { record in
                let tile = FavoriteTile(
                    record: record, model: model(record.id), icon: icons[record.id],
                    isSelected: record.id == selectedID, onSelect: onSelect.map { select in { select(record.id) } }
                )
                if let actions {
                    tile
                        .contextMenu {
                            Button("Remove from Favorites") { actions.onRemove(record.id) }
                            Button("Copy Link") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(model(record.id)?.url ?? record.url, forType: .string)
                            }
                            Button("Move to New Window") { actions.onMoveToNewWindow(record.id) }
                                .disabled(!actions.canMoveToNewWindow(record.id))
                            KeepAwakeToggle(tabID: record.id)
                            Divider()
                            Button("Unload Tab") { actions.onClose(record.id) }
                        }
                        // Middle-click unloads it too (WindowState.closeTab keeps favorites).
                        .closesOnMiddleClick { actions.onClose(record.id) }
                        // Dragged out of the grid onto Pinned or Today, it leaves Favorites.
                        .onDrag {
                            actions.onDragStart(record.id)
                            return SidebarDragItem.tab(record.id).itemProvider
                        }
                        .overlay(alignment: .leading) {
                            if actions.dropTarget == .beforeFavorite(record.id) {
                                Capsule().fill(Theme.astralBlue).frame(width: 2).offset(x: -4).allowsHitTesting(false)
                            }
                        }
                        .onDrop(of: [SidebarDragItem.type], delegate: actions.dropDelegate(record.id))
                } else {
                    tile
                }
            }
            ForEach(0..<emptySlots, id: \.self) { _ in
                AddFavoriteTile(help: addHelp, onAdd: onAdd)
                    .modifier(GridDrop(delegate: actions?.dropDelegate(nil)))
            }
        }
        .overlay {
            if actions?.dropTarget == .endOfFavorites {
                RoundedRectangle(cornerRadius: Theme.rowRadius).strokeBorder(Theme.astralBlue, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .modifier(GridDrop(delegate: actions?.dropDelegate(nil)))
    }
}

/// Drops on the grid outside the tiles go to the end of Favorites.
private struct GridDrop: ViewModifier {
    let delegate: TabDropDelegate?

    func body(content: Content) -> some View {
        if let delegate {
            content.onDrop(of: [SidebarDragItem.type], delegate: delegate)
        } else {
            content
        }
    }
}

/// An empty slot with a + (as in Arc): adds to Favorites. Faint dashed outline, brighter
/// under the pointer.
private struct AddFavoriteTile: View {
    let help: String
    let onAdd: (() -> Void)?

    @State private var hovering = false
    @Environment(\.themePalette) private var palette

    var body: some View {
        Image(systemName: "plus")
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(isLit ? palette.primaryText.color : palette.tertiaryText.color)
            .frame(maxWidth: .infinity)
            .frame(height: Theme.favoriteTileHeight)
            .background(
                RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
                    .fill(isLit ? palette.hover.color : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
                    .strokeBorder(palette.tertiaryText.color.opacity(isLit ? 0.6 : 0.35),
                                  style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous))
            .onHover { hovering = $0 }
            .onTapGesture { onAdd?() }
            .help(help)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(help)
            .accessibilityAddTraits(.isButton)
    }

    /// Brighter under the pointer, unless it takes no clicks (the sliding copy).
    private var isLit: Bool { hovering && onAdd != nil }
}

private struct FavoriteTile: View {
    let record: TabRecord
    let model: TabViewModel?
    let icon: NSImage?
    let isSelected: Bool
    let onSelect: (() -> Void)?

    @State private var hovering = false
    @Environment(\.themePalette) private var palette

    var body: some View {
        ZStack {
            if let model {
                TabIcon(model: model)
            } else if let icon {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else {
                Image(systemName: "globe").foregroundColor(palette.secondaryText.color)
            }
        }
        .frame(width: 20, height: 20)
        .frame(maxWidth: .infinity)
        .frame(height: Theme.favoriteTileHeight)
        .background(
            RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
                .fill(fill.color)
        )
        .contentShape(RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous))
        .onHover { hovering = $0 }
        .onTapGesture { onSelect?() }
        .help(model?.displayTitle ?? record.displayTitle)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model?.displayTitle ?? record.displayTitle)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// The selection pill when selected; otherwise a faint tile, brighter under the pointer.
    private var fill: ThemeColor {
        if isSelected { return palette.selection }
        let resting = palette.hover.withAlpha(palette.hover.alpha * 0.8)
        return hovering && onSelect != nil ? palette.hover.withAlpha(palette.hover.alpha * 1.6) : resting
    }
}
