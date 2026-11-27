import SwiftUI
import UsunCore

/// One row of the Pinned section as the sidebar shows it: the tree flattened, with each
/// row's depth. The children of a closed folder are left out; an open folder with
/// nothing in it gets an "Empty" line.
enum PinnedRow: Identifiable, Equatable {
    case tab(TabRecord, depth: Int)
    case folder(FolderRecord, depth: Int)
    case empty(folderID: String, depth: Int)

    var id: String {
        switch self {
        case .tab(let tab, _): return "tab:" + tab.id
        case .folder(let folder, _): return "folder:" + folder.id
        case .empty(let folderID, _): return "empty:" + folderID
        }
    }

    /// The rows of `nodes` (TabList.pinnedTree), depth-first.
    static func rows(_ nodes: [PinnedNode], depth: Int = 0) -> [PinnedRow] {
        nodes.flatMap { node -> [PinnedRow] in
            switch node {
            case .tab(let tab):
                return [.tab(tab, depth: depth)]
            case .folder(let folder, let children):
                guard folder.isOpen else { return [.folder(folder, depth: depth)] }
                let inside = children.isEmpty ? [.empty(folderID: folder.id, depth: depth + 1)] : rows(children, depth: depth + 1)
                return [.folder(folder, depth: depth)] + inside
            }
        }
    }

    /// How far a row at `depth` is indented.
    static func indent(_ depth: Int) -> CGFloat { CGFloat(depth) * 14 }
}

/// A Pinned folder: its folder icon (filled while open) and title. A click opens or
/// closes it (`onToggle`, which saves).
struct FolderRow: View {
    let folder: FolderRecord
    let depth: Int
    /// nil in the sliding copy of a sidebar (SidebarPeek), which takes no clicks.
    var onToggle: (() -> Void)?

    @State private var hovering = false
    @Environment(\.themePalette) private var palette

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: folder.isOpen ? "folder.fill" : "folder")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(palette.secondaryText.color)
                .frame(width: 16, height: 16)
            Text(folder.title.isEmpty ? "Untitled" : folder.title)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundColor(palette.primaryText.color)
            Spacer(minLength: 0)
        }
        .font(Theme.rowFont)
        .padding(.horizontal, 10)
        .frame(height: Theme.tabRowHeight)
        .background {
            if hovering && onToggle != nil {
                RoundedRectangle(cornerRadius: Theme.rowRadius).fill(palette.hover.color)
            }
        }
        .padding(.leading, PinnedRow.indent(depth))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { onToggle?() }
        .help(folder.isOpen ? "Close Folder" : "Open Folder")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(folder.isOpen ? "open" : "closed")
    }
}

/// The muted "Empty" line inside an open folder with nothing in it.
struct EmptyFolderRow: View {
    let depth: Int
    @Environment(\.themePalette) private var palette

    var body: some View {
        Text("Empty")
            .font(Theme.ui(12))
            .foregroundColor(palette.tertiaryText.color)
            .padding(.leading, 10 + 16 + 8)
            .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
            .padding(.leading, PinnedRow.indent(depth))
    }
}
