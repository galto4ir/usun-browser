/// Where a drop on a sidebar row puts the dragged tab or folder.
public enum DropZone: Sendable, Equatable {
    /// Just before the row, in the row's parent (or section).
    case before
    /// Just after the row, in the row's parent (or section).
    case after
    /// Inside a folder, at its end.
    case into
    /// Inside a folder, at its start (the gap between an open folder's row and its contents).
    case intoStart
}

extension TabList {
    /// What lies below a folder's row, which decides what its bottom edge means.
    public enum FolderRowKind: Sendable {
        /// Closed, or open with nothing in it: the bottom edge is after the folder.
        case closedOrEmpty
        /// Open with contents: the bottom edge is the start of those contents.
        case openWithContents
    }

    /// The zone of a drop `y` points from the top of a row `height` high. A tab row has a
    /// top half (before) and a bottom half (after). A folder row (`folder`) has a top
    /// quarter (before), a middle half (into) and a bottom quarter (after, or the start of
    /// an open folder's contents).
    public static func dropZone(atY y: Double, height: Double, folder: FolderRowKind? = nil) -> DropZone {
        guard let folder else { return y < height / 2 ? .before : .after }
        if y < height * 0.25 { return .before }
        if y > height * 0.75 { return folder == .openWithContents ? .intoStart : .after }
        return .into
    }

    /// Drops `item` (a tab or split, by any of its tabs' ids, or a folder) on the sidebar
    /// row `target` in `zone`. Into a folder: at its end or start, and the folder opens. Before
    /// or after a Pinned row: in that row's folder at any depth. Before or after a Today or
    /// Favorites tab: in that section. Folders stay in Pinned and never go inside themselves.
    /// False, changing nothing, when the drop is refused.
    @discardableResult
    public mutating func drop(_ item: TabListItem, on target: TabListItem, zone: DropZone) -> Bool {
        let item = rowItem(item)
        let target = rowItem(target)
        guard item != target else { return false }
        switch target {
        case .folder(let folderID):
            guard let folder = folder(id: folderID) else { return false }
            switch zone {
            case .into, .intoStart:
                let siblings = items(inFolder: folderID)
                let index = zone == .intoStart ? 0 : (siblings.contains(item) ? siblings.count - 1 : siblings.count)
                guard insert(item, inFolder: folderID, at: index) else { return false }
                setFolder(id: folderID, isOpen: true)
                return true
            case .before, .after:
                return insert(item, beside: target, inFolder: folder.parentID, after: zone == .after)
            }
        case .tab(let tabID):
            guard let row = tab(id: tabID) else { return false }
            let after = zone != .before
            if row.section == .pinned {
                return insert(item, beside: target, inFolder: row.folderID, after: after)
            }
            guard case .tab(let id) = item, let source = tab(id: id) else { return false }  // folders stay in Pinned
            var index = row.position + (after ? 1 : 0)
            if source.section == row.section, source.position < index { index -= 1 }
            if row.section == .favorite, source.splitID != nil { return false }  // favorites are never in splits
            move(id: id, to: row.section, index: index)
            return true
        }
    }

    /// A tab item as its row (a split's lead); folders as they are.
    private func rowItem(_ item: TabListItem) -> TabListItem {
        if case .tab(let id) = item { return .tab(rowID(of: id)) }
        return item
    }

    /// Puts `item` just before or after `target` among the children of `parentID`.
    private mutating func insert(_ item: TabListItem, beside target: TabListItem, inFolder parentID: String?, after: Bool) -> Bool {
        let siblings = items(inFolder: parentID)
        guard var index = siblings.firstIndex(of: target) else { return false }
        if after { index += 1 }
        if let sourceIndex = siblings.firstIndex(of: item), sourceIndex < index { index -= 1 }
        return insert(item, inFolder: parentID, at: index)
    }

    private mutating func insert(_ item: TabListItem, inFolder parentID: String?, at index: Int) -> Bool {
        switch item {
        case .tab(let id): return moveTab(id: id, toFolder: parentID, index: index)
        case .folder(let id): return moveFolder(id: id, toFolder: parentID, index: index)
        }
    }
}
