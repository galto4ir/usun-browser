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

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 6), count: Theme.favoriteColumns)
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(favorites) { record in
                FavoriteTile(
                    record: record, model: model(record.id), icon: icons[record.id],
                    isSelected: record.id == selectedID, onSelect: onSelect.map { select in { select(record.id) } }
                )
            }
        }
    }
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
