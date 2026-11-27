import Foundation

/// One item among the children of a Pinned parent (the top level or a folder).
public enum TabListItem: Hashable, Sendable {
    case tab(String)
    case folder(String)
}

/// The Pinned section as a tree: tabs, and folders with their children.
public enum PinnedNode: Equatable, Sendable, Identifiable {
    case tab(TabRecord)
    case folder(FolderRecord, children: [PinnedNode])

    public var id: TabListItem {
        switch self {
        case .tab(let tab): return .tab(tab.id)
        case .folder(let folder, _): return .folder(folder.id)
        }
    }
}

/// The tabs of one window, in sidebar order: Favorites, the Pinned tree (tabs and nested
/// folders) and Today.
///
/// Positions are always 0…n-1 within Favorites, within Today and within each Pinned parent
/// (the top level or a folder, whose tabs and folders share one sequence). Every tab's
/// `section` matches the array it is in, and only pinned tabs have a `folderID`, always of
/// a folder in the list. Folders never form a cycle.
public struct TabList: Equatable, Sendable {
    public private(set) var favorites: [TabRecord] = []
    /// Every pinned tab, depth-first (a folder's tabs follow the folder's place, closed
    /// folders included).
    public private(set) var pinned: [TabRecord] = []
    public private(set) var today: [TabRecord] = []
    /// Every folder, depth-first.
    public private(set) var folders: [FolderRecord] = []

    /// Archived tabs in `tabs` are ignored (they are not in the sidebar). Broken references
    /// are repaired: a tab in a missing folder, or a folder whose parent is missing or that
    /// is part of a cycle, goes to the top level.
    public init(_ tabs: [TabRecord] = [], folders: [FolderRecord] = []) {
        favorites = tabs.filter { $0.section == .favorite }.sorted { $0.position < $1.position }
        pinned = tabs.filter { $0.section == .pinned }
        today = tabs.filter { $0.section == .today }.sorted { $0.position < $1.position }
        self.folders = folders
        normalize()
    }

    /// Every tab in sidebar order: Favorites, Pinned depth-first, then Today.
    public var all: [TabRecord] { favorites + pinned + today }

    /// True when there are no tabs (empty folders don't count).
    public var isEmpty: Bool { favorites.isEmpty && pinned.isEmpty && today.isEmpty }

    public func tab(id: String) -> TabRecord? {
        favorites.first { $0.id == id } ?? pinned.first { $0.id == id } ?? today.first { $0.id == id }
    }

    public func contains(id: String) -> Bool {
        tab(id: id) != nil
    }

    public func folder(id: String) -> FolderRecord? {
        folders.first { $0.id == id }
    }

    /// The Pinned section as a tree, in order.
    public var pinnedTree: [PinnedNode] {
        func nodes(in parent: String?) -> [PinnedNode] {
            items(inFolder: parent).compactMap { item in
                switch item {
                case .tab(let id): return pinned.first { $0.id == id }.map { .tab($0) }
                case .folder(let id):
                    return folder(id: id).map { .folder($0, children: nodes(in: id)) }
                }
            }
        }
        return nodes(in: nil)
    }

    /// The tabs and folders directly in `folderID` (nil: the top level of Pinned), in order.
    public func items(inFolder folderID: String?) -> [TabListItem] {
        let tabs = pinned.filter { $0.folderID == folderID }.map { ($0.position, TabListItem.tab($0.id)) }
        let subfolders = folders.filter { $0.parentID == folderID }.map { ($0.position, TabListItem.folder($0.id)) }
        return (tabs + subfolders).sorted { $0.0 < $1.0 }.map(\.1)
    }

    // MARK: Tabs

    /// Adds a tab to Today: at the end, or next to the tab that opened it (`afterID`).
    /// Opened from a Today tab, it goes right after that tab; opened from a favorite or a
    /// pinned tab, it goes to the top of Today (new tabs are never pinned). A tab whose id
    /// is already in the list is ignored.
    public mutating func add(_ tab: TabRecord, after afterID: String? = nil) {
        guard !contains(id: tab.id) else { return }
        var tab = tab
        tab.section = .today
        tab.folderID = nil
        if let afterID, let anchor = self.tab(id: afterID) {
            let index = anchor.section == .today ? anchor.position + 1 : 0
            today.insert(tab, at: min(max(index, 0), today.count))
        } else {
            today.append(tab)
        }
        normalize()
    }

    @discardableResult
    public mutating func remove(id: String) -> TabRecord? {
        var removed: TabRecord?
        if let index = favorites.firstIndex(where: { $0.id == id }) {
            removed = favorites.remove(at: index)
        } else if let index = pinned.firstIndex(where: { $0.id == id }) {
            removed = pinned.remove(at: index)
        } else if let index = today.firstIndex(where: { $0.id == id }) {
            removed = today.remove(at: index)
        }
        if removed != nil { normalize() }
        return removed
    }

    /// Moves a tab so it ends up at `index` in `section` (clamped to the valid range). For
    /// `.pinned` that is the top level of Pinned; see `moveTab(id:toFolder:index:)` for folders.
    public mutating func move(id: String, to section: TabSection, index: Int) {
        precondition(section != .archived, "archived tabs are not in a TabList")
        if section == .pinned {
            moveTab(id: id, toFolder: nil, index: index)
            return
        }
        guard var tab = remove(id: id) else { return }
        tab.section = section
        tab.folderID = nil
        if section == .favorite {
            favorites.insert(tab, at: min(max(index, 0), favorites.count))
        } else {
            today.insert(tab, at: min(max(index, 0), today.count))
        }
        normalize()
    }

    /// Moves a tab into Pinned, so it ends up at `index` (clamped) among the children of
    /// `folderID` (nil: the top level). False, changing nothing, if there is no such tab
    /// or folder.
    @discardableResult
    public mutating func moveTab(id: String, toFolder folderID: String?, index: Int) -> Bool {
        guard contains(id: id), folderID.map({ folder(id: $0) != nil }) ?? true,
              var tab = remove(id: id) else { return false }
        tab.section = .pinned
        tab.folderID = folderID
        tab.position = Int.max
        var siblings = items(inFolder: folderID)
        pinned.append(tab)
        siblings.insert(.tab(id), at: min(max(index, 0), siblings.count))
        place(siblings, in: folderID)
        return true
    }

    /// Changes a tab's content (URL, titles, dates). Its id, profile, section, folder and
    /// position stay.
    public mutating func update(id: String, _ change: (inout TabRecord) -> Void) {
        if let index = favorites.firstIndex(where: { $0.id == id }) {
            favorites[index] = Self.updated(favorites[index], change)
        } else if let index = pinned.firstIndex(where: { $0.id == id }) {
            pinned[index] = Self.updated(pinned[index], change)
        } else if let index = today.firstIndex(where: { $0.id == id }) {
            today[index] = Self.updated(today[index], change)
        }
    }

    // MARK: Folders

    /// Adds `folder` to Pinned at `index` (clamped) among the children of `parentID` (nil:
    /// the top level); by default at the top. False, changing nothing, if its id is taken
    /// or there is no such parent.
    @discardableResult
    public mutating func addFolder(_ folder: FolderRecord, inFolder parentID: String? = nil, at index: Int = 0) -> Bool {
        guard self.folder(id: folder.id) == nil, parentID.map({ self.folder(id: $0) != nil }) ?? true else { return false }
        var folder = folder
        folder.parentID = parentID
        folder.position = Int.max
        var siblings = items(inFolder: parentID)
        folders.append(folder)
        siblings.insert(.folder(folder.id), at: min(max(index, 0), siblings.count))
        place(siblings, in: parentID)
        return true
    }

    public mutating func renameFolder(id: String, to title: String) {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[index].title = title
    }

    public mutating func setFolder(id: String, isOpen: Bool) {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[index].isOpen = isOpen
    }

    public mutating func toggleFolder(id: String) {
        guard let folder = folder(id: id) else { return }
        setFolder(id: id, isOpen: !folder.isOpen)
    }

    /// Moves a folder (with everything in it) so it ends up at `index` (clamped) among the
    /// children of `parentID` (nil: the top level). False, changing nothing, if there is no
    /// such folder or parent, or the parent is the folder itself or one of its subfolders.
    @discardableResult
    public mutating func moveFolder(id: String, toFolder parentID: String?, index: Int) -> Bool {
        guard folder(id: id) != nil else { return false }
        if let parentID {
            guard folder(id: parentID) != nil, parentID != id, !isFolder(parentID, inside: id) else { return false }
        }
        // The old parent's gap is closed by `place`, which renumbers every parent.
        var siblings = items(inFolder: parentID).filter { $0 != .folder(id) }
        siblings.insert(.folder(id), at: min(max(index, 0), siblings.count))
        place(siblings, in: parentID)
        return true
    }

    /// Deletes a folder with its subfolders and their tabs. Returns the ids of the tabs it
    /// held, depth-first, so the caller can close them (none if there is no such folder).
    @discardableResult
    public mutating func removeFolder(id: String) -> [String] {
        guard folder(id: id) != nil else { return [] }
        var removed: Set<String> = [id]
        for folder in folders where folder.parentID.map({ removed.contains($0) }) ?? false {
            removed.insert(folder.id) // depth-first order: parents come before their children
        }
        let tabIDs = pinned.filter { $0.folderID.map { removed.contains($0) } ?? false }.map(\.id)
        pinned.removeAll { $0.folderID.map { removed.contains($0) } ?? false }
        folders.removeAll { removed.contains($0.id) }
        normalize()
        return tabIDs
    }

    /// True if folder `id` is somewhere inside folder `ancestor`.
    private func isFolder(_ id: String, inside ancestor: String) -> Bool {
        var parent = folder(id: id)?.parentID
        var seen: Set<String> = []
        while let current = parent, seen.insert(current).inserted {
            if current == ancestor { return true }
            parent = folder(id: current)?.parentID
        }
        return false
    }

    // MARK: Order

    /// ⌘1…⌘8 pick that tab in sidebar order; ⌘9 always picks the last one.
    public func tab(forShortcut number: Int) -> TabRecord? {
        let tabs = all
        guard !tabs.isEmpty, (1...9).contains(number) else { return nil }
        if number == 9 { return tabs.last }
        return number <= tabs.count ? tabs[number - 1] : nil
    }

    /// The tab `offset` places away from `id` in sidebar order, wrapping around.
    public func neighbor(of id: String, offset: Int) -> TabRecord? {
        let tabs = all
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return nil }
        let count = tabs.count
        return tabs[((index + offset) % count + count) % count]
    }

    /// The tab to select after closing `id`: the one below it, else the one above.
    public func selectionAfterRemoving(id: String) -> String? {
        let tabs = all
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return nil }
        if index + 1 < tabs.count { return tabs[index + 1].id }
        return index > 0 ? tabs[index - 1].id : nil
    }

    // MARK: Invariants

    /// Puts `items` in `parent` in this order, then restores the invariants.
    private mutating func place(_ items: [TabListItem], in parent: String?) {
        for (position, item) in items.enumerated() {
            switch item {
            case .tab(let id):
                if let index = pinned.firstIndex(where: { $0.id == id }) {
                    pinned[index].folderID = parent
                    pinned[index].position = position
                }
            case .folder(let id):
                if let index = folders.firstIndex(where: { $0.id == id }) {
                    folders[index].parentID = parent
                    folders[index].position = position
                }
            }
        }
        normalize()
    }

    /// Restores the invariants (see the type's description), keeping the current order:
    /// by position, ties in the order the items are stored.
    private mutating func normalize() {
        for index in favorites.indices {
            favorites[index].position = index
            favorites[index].section = .favorite
            favorites[index].folderID = nil
        }
        for index in today.indices {
            today[index].position = index
            today[index].section = .today
            today[index].folderID = nil
        }

        // Folders: unique ids, parents that exist, no cycles.
        var seenFolders: Set<String> = []
        var folderList = folders.filter { seenFolders.insert($0.id).inserted }
        let folderIDs = seenFolders
        for index in folderList.indices {
            if let parent = folderList[index].parentID, parent == folderList[index].id || !folderIDs.contains(parent) {
                folderList[index].parentID = nil
            }
        }
        var parentOf = Dictionary(uniqueKeysWithValues: folderList.map { ($0.id, $0.parentID) })
        for index in folderList.indices {
            var visited: Set<String> = [folderList[index].id]
            var parent = parentOf[folderList[index].id] ?? nil
            while let current = parent {
                if !visited.insert(current).inserted {
                    folderList[index].parentID = nil
                    parentOf[folderList[index].id] = .some(nil)
                    break
                }
                parent = parentOf[current] ?? nil
            }
        }

        // Pinned tabs: unique ids, folders that exist.
        var seenTabs: Set<String> = []
        let pinnedTabs = pinned.filter { seenTabs.insert($0.id).inserted }
        var children: [String?: [(position: Int, order: Int, item: TabListItem)]] = [:]
        for (order, folder) in folderList.enumerated() {
            children[folder.parentID, default: []].append((folder.position, order, .folder(folder.id)))
        }
        for (order, tab) in pinnedTabs.enumerated() {
            let parent = tab.folderID.flatMap { folderIDs.contains($0) ? $0 : nil }
            children[parent, default: []].append((tab.position, folderList.count + order, .tab(tab.id)))
        }

        let tabsByID = Dictionary(uniqueKeysWithValues: pinnedTabs.map { ($0.id, $0) })
        let foldersByID = Dictionary(uniqueKeysWithValues: folderList.map { ($0.id, $0) })
        var newPinned: [TabRecord] = []
        var newFolders: [FolderRecord] = []
        func visit(_ parent: String?) {
            let sorted = (children[parent] ?? []).sorted { ($0.position, $0.order) < ($1.position, $1.order) }
            for (position, entry) in sorted.enumerated() {
                switch entry.item {
                case .tab(let id):
                    guard var tab = tabsByID[id] else { continue }
                    tab.section = .pinned
                    tab.folderID = parent
                    tab.position = position
                    newPinned.append(tab)
                case .folder(let id):
                    guard var folder = foldersByID[id] else { continue }
                    folder.parentID = parent
                    folder.position = position
                    newFolders.append(folder)
                    visit(id)
                }
            }
        }
        visit(nil)
        pinned = newPinned
        folders = newFolders
    }

    private static func updated(_ tab: TabRecord, _ change: (inout TabRecord) -> Void) -> TabRecord {
        var copy = tab
        change(&copy)
        copy.id = tab.id
        copy.profileID = tab.profileID
        copy.section = tab.section
        copy.position = tab.position
        copy.folderID = tab.folderID
        return copy
    }
}
