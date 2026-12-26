import AppKit
import SwiftUI
import UsunCore

/// One pane of a split row: its icon and title, and × under the pointer (`onClose`; nil in
/// the peek). The focused pane of the shown split has a thin Astral Blue outline.
struct SplitCellLabel: View {
    let icon: NSImage?
    let title: String
    let isFocused: Bool
    let showsFocus: Bool
    var hovering = false
    var onClose: (() -> Void)?
    @Environment(\.themePalette) private var palette

    var body: some View {
        HStack(spacing: 6) {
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
            Spacer(minLength: 0)
            if hovering, let onClose {
                SplitButton(symbol: "xmark", help: "Close Tab", width: 18, action: onClose)
            }
        }
        .padding(.leading, 7)
        .padding(.trailing, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: Theme.rowRadius - 3)
            if showsFocus && isFocused {
                shape.fill(palette.selection.color)
                    .overlay(shape.strokeBorder(Theme.astralBlue.opacity(0.55), lineWidth: 1))
            } else {
                shape.fill(palette.hover.color.opacity(hovering ? 1 : 0.5))
            }
        }
    }
}

/// A small icon button of the split's card, lit under the pointer.
struct SplitButton: View {
    let symbol: String
    let help: String
    var width: CGFloat = 22
    var isOn = false
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.themePalette) private var palette

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: width, height: 20)
                .foregroundColor(isOn ? Theme.astralBlue : hovering ? palette.primaryText.color : palette.secondaryText.color)
                .background(RoundedRectangle(cornerRadius: 5).fill(hovering ? palette.hover.color : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .onHover { hovering = $0 }
    }
}

extension SplitLayout.Arrangement {
    var symbol: String {
        switch self {
        case .sideBySide: return "rectangle.split.2x1"
        case .stacked: return "rectangle.split.1x2"
        case .grid: return "rectangle.split.2x2"
        }
    }

    var title: String {
        switch self {
        case .sideBySide: return "Side by Side"
        case .stacked: return "Stacked"
        case .grid: return "Grid"
        }
    }
}

/// The header of a split's card, as in Usun Terminal: its layout and pane count; under the
/// pointer, the buttons (`actions`; nil in the peek).
struct SplitHeader: View {
    struct Actions {
        var onArrange: (SplitLayout.Arrangement) -> Void
        var onSeparate: () -> Void
        var onClose: () -> Void
    }

    let layout: SplitLayout
    var hovering = false
    var actions: Actions?
    @Environment(\.themePalette) private var palette

    var body: some View {
        let current = layout.arrangement
        HStack(spacing: 7) {
            Image(systemName: (current ?? .grid).symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Theme.astralBlue)
            Text("Split")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(palette.secondaryText.color)
                .lineLimit(1)
            Spacer(minLength: 0)
            if hovering, let actions {
                HStack(spacing: 1) {
                    ForEach(SplitLayout.Arrangement.allCases.filter { layout.arranged($0) != nil }, id: \.self) { arrangement in
                        SplitButton(symbol: arrangement.symbol, help: arrangement.title, isOn: arrangement == current) {
                            actions.onArrange(arrangement)
                        }
                    }
                    Rectangle().fill(palette.hairline.color).frame(width: 1, height: 12).padding(.horizontal, 3)
                    SplitButton(symbol: "square.on.square", help: "Separate Tabs", action: actions.onSeparate)
                    SplitButton(symbol: "xmark", help: "Close Split", action: actions.onClose)
                }
            } else {
                Text("\(layout.paneCount)")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(palette.secondaryText.color)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(palette.hover.color))
                    .padding(.trailing, 4)
            }
        }
        .padding(.leading, 7)
        .frame(height: SplitCard<EmptyView>.headerHeight)
        .contentShape(Rectangle())
    }
}

/// A split's card: the header, then its panes two to a line (an odd last one is as wide as
/// both). Shared by the live row and the peek.
struct SplitCard<Cell: View>: View {
    let layout: SplitLayout
    let isSelected: Bool
    var hovering = false
    var selectionPill: Namespace.ID?
    var header: AnyView?
    /// The pane at an index of the layout's reading order.
    @ViewBuilder let cell: (Int) -> Cell

    static var headerHeight: CGFloat { 26 }
    static var cellHeight: CGFloat { 28 }
    static var gap: CGFloat { 3 }
    static var inset: CGFloat { 4 }

    static func height(panes: Int) -> CGFloat {
        let lines = CGFloat((panes + 1) / 2)
        return inset * 2 + headerHeight + lines * cellHeight + (lines - 1) * gap
    }

    var body: some View {
        let count = layout.paneCount
        VStack(spacing: 0) {
            if let header { header } else { SplitHeader(layout: layout) }
            VStack(spacing: Self.gap) {
                ForEach(Array(stride(from: 0, to: count, by: 2)), id: \.self) { start in
                    HStack(spacing: Self.gap) {
                        ForEach(start..<min(start + 2, count), id: \.self) { cell($0) }
                    }
                    .frame(height: Self.cellHeight)
                }
            }
        }
        .font(Theme.rowFont)
        .padding(Self.inset)
        .frame(height: Self.height(panes: count))
        .background { SplitRowBackground(isSelected: isSelected, hovering: hovering, selectionPill: selectionPill) }
    }
}

/// The card's background: the selection pill (shared with the tab rows, so it glides
/// between them) or a fainter fill. Shared by the live row and the peek.
struct SplitRowBackground: View {
    let isSelected: Bool
    let hovering: Bool
    let selectionPill: Namespace.ID?
    @Environment(\.themePalette) private var palette

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.rowRadius)
        Group {
            if isSelected {
                let pill = shape.fill(palette.selection.color.opacity(0.55))
                if let selectionPill {
                    pill.matchedGeometryEffect(id: "selection", in: selectionPill)
                } else {
                    pill
                }
            } else {
                shape.fill(palette.hover.color.opacity(hovering ? 0.8 : 0.4))
            }
        }
        .overlay(shape.strokeBorder(palette.hairline.color, lineWidth: 1))
    }
}

/// A split in the sidebar (spec 2026-12-15 §4.4): a card with a cell per pane in
/// reading order, and the split's buttons under the pointer. A click on a cell shows the split with that pane focused.
struct SplitRow: View {
    struct Actions {
        var onSelect: (String) -> Void
        var onRemoveFromSplit: (String) -> Void
        /// Moves the tab's pane to an edge of the split.
        var canMovePane: (String, SplitEdge) -> Bool
        var onMovePane: (String, SplitEdge) -> Void
        /// A cell's drag begins: over the sidebar the whole split moves, over the pages its pane.
        var onDragStart: (String) -> Void
        /// The header's drag begins: the whole split, only within the sidebar.
        var onRowDragStart: () -> Void
        var onClose: (String) -> Void
        var onArrange: (SplitLayout.Arrangement) -> Void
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
        SplitCard(
            layout: split.layout, isSelected: isSelected, hovering: hovering, selectionPill: selectionPill,
            header: AnyView(header)
        ) { index in
            if models.indices.contains(index) {
                let model = models[index]
                let isFocused = split.focusedTabID == model.id
                Cell(model: model, isFocused: isFocused, showsFocus: isSelected, onClose: { actions.onClose(model.id) })
                    .id(model.id)
                    .contentShape(Rectangle())
                    .onTapGesture { actions.onSelect(model.id) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(model.displayTitle)
                    .accessibilityAddTraits(isSelected && isFocused ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { actions.onSelect(model.id) }
                    .accessibilityAction(named: "Close Tab") { actions.onClose(model.id) }
                    .closesOnMiddleClick { actions.onClose(model.id) }
                    .onDrag {
                        actions.onDragStart(model.id)
                        return SidebarDragItem.tab(model.id).itemProvider
                    }
                    .contextMenu {
                        SwiftUI.Menu("Move Pane") {
                            movePaneButton("Left", .left, model.id)
                            movePaneButton("Right", .right, model.id)
                            movePaneButton("Top", .top, model.id)
                            movePaneButton("Bottom", .bottom, model.id)
                        }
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
        // The padding and the gaps between cells belong to the row (its menu, hover).
        .contentShape(Rectangle())
        .contextMenu { rowMenuItems }
        .onHover { hovering = $0 }
    }

    /// Drags the whole split; a click shows it.
    private var header: some View {
        SplitHeader(layout: split.layout, hovering: hovering, actions: SplitHeader.Actions(
            onArrange: actions.onArrange, onSeparate: actions.onSeparate, onClose: actions.onCloseSplit
        ))
        .onTapGesture { if let id = split.focusedTabID ?? models.first?.id { actions.onSelect(id) } }
        .onDrag {
            actions.onRowDragStart()
            return SidebarDragItem.tab(models.first?.id ?? "").itemProvider
        }
    }

    private func movePaneButton(_ title: String, _ edge: SplitEdge, _ id: String) -> some View {
        Button(title) { actions.onMovePane(id, edge) }
            .disabled(!actions.canMovePane(id, edge))
    }

    /// The row's menu (spec §4.4); a cell's menu ends with it too.
    @ViewBuilder
    private var rowMenuItems: some View {
        Button("Separate Tabs", action: actions.onSeparate)
        SwiftUI.Menu("Move to Folder") {
            Button("Pinned") { actions.onMoveToFolder(nil) }
                .disabled(isPinned && folderID == nil)
            ForEach(folders) { choice in
                Button(choice.title) { actions.onMoveToFolder(choice.id) }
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
        let onClose: () -> Void
        @State private var hovering = false

        var body: some View {
            SplitCellLabel(icon: model.favicon, title: model.displayTitle, isFocused: isFocused, showsFocus: showsFocus,
                           hovering: hovering, onClose: onClose)
                .onHover { hovering = $0 }
                .help(model.displayTitle)
        }
    }
}
