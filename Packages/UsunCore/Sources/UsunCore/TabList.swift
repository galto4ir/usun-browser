import Foundation

/// One item among the children of a Pinned parent (the top level or a folder).
public enum TabListItem: Hashable, Sendable {
    case tab(String)
    case folder(String)

    public var isFolder: Bool {
        if case .folder = self { return true }
        return false
    }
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

/// The tabs of one window, in sidebar order: Favorites, Pinned (tabs, and folders of tabs)
/// and Today. Folders are one level deep: a folder holds tabs, never another folder.
///
/// Positions are always 0…n-1 within Favorites, within Today and within each Pinned parent
/// (the top level or a folder, whose tabs and folders share one sequence). Every tab's
/// `section` matches the array it is in, and only pinned tabs have a `folderID`, always of
/// a folder in the list.
///
/// A split (2–4 tabs shown together) is one row: its **lead** tab is in Pinned or Today
/// like any tab, and its other tabs (`members`) are kept aside with the lead's section,
/// folder and position. `slots` are the rows; `all` lists every tab, a split's in reading
/// order. Operations given a member's id act on its split's row. Which tab leads may
/// change across a reload (after loading, the first in reading order leads), so row ids
/// are not stable across launches.
public struct TabList: Equatable, Sendable {
    public private(set) var favorites: [TabRecord] = []
    /// Every pinned tab, depth-first (a folder's tabs follow the folder's place, closed
    /// folders included).
    public private(set) var pinned: [TabRecord] = []
    public private(set) var today: [TabRecord] = []
    /// Every folder, depth-first.
    public private(set) var folders: [FolderRecord] = []
    /// The splits, each with 2–4 tabs, one of which leads its row.
    public private(set) var splits: [SplitRecord] = []
    /// The tabs of splits other than their leads, by id.
    private var members: [String: TabRecord] = [:]

    /// Archived tabs in `tabs` are ignored (they are not in the sidebar). Broken references
    /// are repaired: a tab in a missing folder goes to the top level, and so does a folder
    /// inside another (saved by an older version, or imported from Arc): it goes right after
    /// the folder it was in, with its tabs; a split keeps only its tabs (at most 4,
    /// never favorites), and one left with fewer than 2 ends.
    public init(_ tabs: [TabRecord] = [], folders: [FolderRecord] = [], splits: [SplitRecord] = []) {
        var plain: [TabRecord] = []
        var groups: [String: [TabRecord]] = [:]
        let known = Set(splits.map(\.id))
        for var tab in tabs where tab.section != .archived {
            if let splitID = tab.splitID, known.contains(splitID), tab.section != .favorite {
                groups[splitID, default: []].append(tab)
            } else {
                tab.splitID = nil
                plain.append(tab)
            }
        }
        var seen: Set<String> = []
        for var split in splits where seen.insert(split.id).inserted {
            // Stable: ties keep the given order (`all` lists a split's tabs in reading order).
            let group = (groups[split.id] ?? []).enumerated()
                .sorted { Self.rowOrder($0.element, $0.offset) < Self.rowOrder($1.element, $1.offset) }
                .map(\.element)
            let layout = split.layout.repaired(keeping: group.map(\.id))
            let inLayout = Set(layout?.tabIDs ?? [])
            let kept = group.filter { inLayout.contains($0.id) }
            let unsplit = { (tab: TabRecord) -> TabRecord in var tab = tab; tab.splitID = nil; return tab }
            plain += group.filter { !inLayout.contains($0.id) }.map(unsplit)
            guard let layout, kept.count >= 2 else {
                plain += kept.map(unsplit)
                continue
            }
            split.layout = layout
            if !(split.focusedTabID.map(layout.contains) ?? false) { split.focusedTabID = layout.tabIDs.first }
            plain.append(kept[0])
            for member in kept.dropFirst() { members[member.id] = member }
            self.splits.append(split)
        }
        favorites = plain.filter { $0.section == .favorite }.sorted { $0.position < $1.position }
        pinned = plain.filter { $0.section == .pinned }
        today = plain.filter { $0.section == .today }.sorted { $0.position < $1.position }
        self.folders = folders
        normalize()
        flattenFolders()
    }

    /// Moves every folder inside another out, right after the top-level folder around it.
    private mutating func flattenFolders() {
        guard folders.contains(where: { $0.parentID != nil }) else { return }
        // `folders` is depth-first: it starts with a top-level folder, and a folder's
        // subfolders follow it.
        var top = items(inFolder: nil)
        var index = 0
        for folder in folders {
            if folder.parentID == nil {
                index = (top.firstIndex(of: .folder(folder.id)) ?? top.count - 1) + 1
            } else {
                top.insert(.folder(folder.id), at: index)
                index += 1
            }
        }
        place(top, in: nil)
    }

    /// Pinned before Today, then by position, then as given: the lead is a split's first
    /// tab in this order.
    private static func rowOrder(_ tab: TabRecord, _ given: Int) -> (Int, Int, Int) {
        (tab.section == .pinned ? 0 : 1, tab.position, given)
    }

    /// Every tab in sidebar order: Favorites, Pinned depth-first, then Today; a split's
    /// tabs in reading order at its row.
    public var all: [TabRecord] { favorites + pinned.flatMap(expanded) + today.flatMap(expanded) }

    /// The rows: Favorites, Pinned depth-first, Today; a split is its lead.
    public var slots: [TabRecord] { favorites + pinned + today }

    /// True when there are no tabs (empty folders don't count).
    public var isEmpty: Bool { favorites.isEmpty && pinned.isEmpty && today.isEmpty }

    public func tab(id: String) -> TabRecord? {
        favorites.first { $0.id == id } ?? pinned.first { $0.id == id } ?? today.first { $0.id == id } ?? members[id]
    }

    public func split(id: String) -> SplitRecord? {
        splits.first { $0.id == id }
    }

    public func split(containing tabID: String) -> SplitRecord? {
        tab(id: tabID)?.splitID.flatMap { split(id: $0) }
    }

    /// The split's tabs in reading order.
    public func tabs(inSplit id: String) -> [TabRecord] {
        split(id: id).map { $0.layout.tabIDs.compactMap { tab(id: $0) } } ?? []
    }

    private func expanded(_ row: TabRecord) -> [TabRecord] {
        guard let split = row.splitID.flatMap({ split(id: $0) }) else { return [row] }
        return split.layout.tabIDs.compactMap { $0 == row.id ? row : members[$0] }
    }

    /// The id of the row that shows `tabID`: for a split's other tabs, the split's lead
    /// (the tab that is its row); for any other id (a lead, a lone tab, a favorite or an
    /// unknown id), the id itself.
    public func rowID(of tabID: String) -> String {
        guard let splitID = members[tabID]?.splitID, let lead = leadID(of: splitID) else { return tabID }
        return lead
    }

    private func leadID(of splitID: String) -> String? {
        (pinned + today).first { $0.splitID == splitID }?.id
    }

    /// What choosing a row shows: a split's focused tab, else the row's tab.
    private func shown(_ row: TabRecord) -> TabRecord {
        guard let id = row.splitID.flatMap({ split(id: $0) })?.focusedTabID, let tab = tab(id: id) else { return row }
        return tab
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
        tab.splitID = nil
        if let afterID, let anchor = self.tab(id: afterID) {
            let index = anchor.section == .today ? anchor.position + 1 : 0
            today.insert(tab, at: min(max(index, 0), today.count))
        } else {
            today.append(tab)
        }
        normalize()
    }

    /// Removes a tab. A tab in a split leaves it first (the split shrinks or ends).
    @discardableResult
    public mutating func remove(id: String) -> TabRecord? {
        if let splitID = tab(id: id)?.splitID { takeOutOfSplit(id, splitID: splitID) }
        return removeRow(id)
    }

    /// Removes row `id` as it is (a split's lead stays its lead). `normalizing: false` is
    /// for a move that puts the row back right away: normalizing in between would drop the
    /// split, whose lead is missing for a moment.
    @discardableResult
    private mutating func removeRow(_ id: String, normalizing: Bool = true) -> TabRecord? {
        var removed: TabRecord?
        if let index = favorites.firstIndex(where: { $0.id == id }) {
            removed = favorites.remove(at: index)
        } else if let index = pinned.firstIndex(where: { $0.id == id }) {
            removed = pinned.remove(at: index)
        } else if let index = today.firstIndex(where: { $0.id == id }) {
            removed = today.remove(at: index)
        }
        if removed != nil, normalizing { normalize() }
        return removed
    }

    /// Moves a tab so it ends up at `index` in `section` (clamped to the valid range). For
    /// `.pinned` that is the top level of Pinned; see `moveTab(id:toFolder:index:)` for folders.
    public mutating func move(id: String, to section: TabSection, index: Int) {
        let id = rowID(of: id)
        precondition(section != .archived, "archived tabs are not in a TabList")
        if section == .favorite, tab(id: id)?.splitID != nil { return }  // favorites are never in splits
        if section == .pinned {
            moveTab(id: id, toFolder: nil, index: index)
            return
        }
        guard var tab = removeRow(id, normalizing: false) else { return }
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
        let id = rowID(of: id)
        guard contains(id: id), folderID.map({ folder(id: $0) != nil }) ?? true,
              var tab = removeRow(id, normalizing: false) else { return false }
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
        } else if let member = members[id] {
            members[id] = Self.updated(member, change)
        }
    }

    // MARK: Folders

    /// Adds `folder` to Pinned at `index` (clamped) among its top level; by default at the
    /// top. False, changing nothing, if its id is taken.
    @discardableResult
    public mutating func addFolder(_ folder: FolderRecord, at index: Int = 0) -> Bool {
        guard self.folder(id: folder.id) == nil else { return false }
        var folder = folder
        folder.parentID = nil
        folder.position = Int.max
        var siblings = items(inFolder: nil)
        folders.append(folder)
        siblings.insert(.folder(folder.id), at: min(max(index, 0), siblings.count))
        place(siblings, in: nil)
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

    /// Moves a folder (with its tabs) so it ends up at `index` (clamped) in Pinned's top
    /// level. False, changing nothing, if there is no such folder.
    @discardableResult
    public mutating func moveFolder(id: String, index: Int) -> Bool {
        guard folder(id: id) != nil else { return false }
        var siblings = items(inFolder: nil).filter { $0 != .folder(id) }
        siblings.insert(.folder(id), at: min(max(index, 0), siblings.count))
        place(siblings, in: nil)
        return true
    }

    /// Deletes a folder with its tabs. Returns those tabs' ids, in order, so the caller can
    /// close them (none if there is no such folder).
    @discardableResult
    public mutating func removeFolder(id: String) -> [String] {
        guard folder(id: id) != nil else { return [] }
        let removedRows = pinned.filter { $0.folderID == id }
        let tabIDs = removedRows.flatMap { expanded($0).map(\.id) }
        let removedSplits = Set(removedRows.compactMap(\.splitID))
        pinned.removeAll { $0.folderID == id }
        members = members.filter { !removedSplits.contains($0.value.splitID ?? "") }
        splits.removeAll { removedSplits.contains($0.id) }
        folders.removeAll { $0.id == id }
        normalize()
        return tabIDs
    }

    // MARK: Order

    /// ⌘1…⌘8 pick that row in sidebar order; ⌘9 always picks the last one. A split's row
    /// gives its focused tab.
    public func tab(forShortcut number: Int) -> TabRecord? {
        let rows = slots
        guard !rows.isEmpty, (1...9).contains(number) else { return nil }
        if number == 9 { return rows.last.map(shown) }
        return number <= rows.count ? shown(rows[number - 1]) : nil
    }

    /// The row `offset` places away from `id`'s row, wrapping around (a split's focused tab).
    public func neighbor(of id: String, offset: Int) -> TabRecord? {
        let rows = slots
        let row = rowID(of: id)
        guard let index = rows.firstIndex(where: { $0.id == row }) else { return nil }
        let count = rows.count
        return shown(rows[((index + offset) % count + count) % count])
    }

    /// The tab to select after closing `id`: in a split, the next pane (else the previous);
    /// otherwise the row below, else the row above.
    public func selectionAfterRemoving(id: String) -> String? {
        if let layout = split(containing: id)?.layout {
            return layout.neighbor(of: id, offset: 1) ?? layout.neighbor(of: id, offset: -1)
        }
        return selectionAfterRemovingRow(id)
    }

    /// The tab to select after closing every tab of split `id` ("Close Split"): the row
    /// below the split's (its shown tab), else the row above; nil if there is none.
    public func selectionAfterRemovingSplit(id: String) -> String? {
        leadID(of: id).flatMap(selectionAfterRemovingRow)
    }

    private func selectionAfterRemovingRow(_ rowID: String) -> String? {
        let rows = slots
        guard let index = rows.firstIndex(where: { $0.id == rowID }) else { return nil }
        if index + 1 < rows.count { return shown(rows[index + 1]).id }
        return index > 0 ? shown(rows[index - 1]).id : nil
    }

    // MARK: Splits

    /// Puts tab `tabID` beside pane `paneID` on `edge`. A pane on its own becomes a split;
    /// the tab leaves its row (or another split) and gets the focus. False, changing
    /// nothing, for favorites, unknown ids, a tab already in that split or a full split.
    @discardableResult
    public mutating func insert(_ tabID: String, beside paneID: String, edge: SplitEdge) -> Bool {
        guard tabID != paneID, let pane = tab(id: paneID), let moving = tab(id: tabID),
              pane.section != .favorite, moving.section != .favorite else { return false }
        if let splitID = moving.splitID, splitID == pane.splitID { return false }
        let base = pane.splitID.flatMap { split(id: $0) }?.layout ?? .pane(paneID)
        guard let layout = base.inserting(tabID, beside: paneID, edge: edge) else { return false }
        if let other = moving.splitID {
            takeOutOfSplit(tabID, splitID: other)
            // Only a bug could keep it there; removing it would leave its split without a lead.
            guard tab(id: tabID)?.splitID == nil else { return false }
        }
        guard var record = removeRow(tabID) else { return false }
        let splitID: String
        if let existing = tab(id: paneID)?.splitID, let index = splits.firstIndex(where: { $0.id == existing }) {
            splits[index].layout = layout
            splits[index].focusedTabID = tabID
            splitID = existing
        } else {
            let split = SplitRecord(profileID: pane.profileID, layout: layout, focusedTabID: tabID)
            splits.append(split)
            splitID = split.id
            setRowSplitID(paneID, to: split.id)
        }
        record.splitID = splitID
        members[tabID] = record
        normalize()
        return true
    }

    /// "Remove from Split": the tab gets a row of its own right after the split's.
    public mutating func removeFromSplit(_ tabID: String) {
        guard let splitID = tab(id: tabID)?.splitID else { return }
        takeOutOfSplit(tabID, splitID: splitID)
    }

    /// "Separate Tabs": the split's tabs become rows of their own, in reading order,
    /// where the split's row was.
    public mutating func dissolveSplit(id: String) {
        guard let record = split(id: id), let leadID = leadID(of: id) else { return }
        let order = record.layout.tabIDs
        if let first = order.first, first != leadID, let firstRecord = members.removeValue(forKey: first),
           let lead = tab(id: leadID) {
            replaceRow(leadID, with: firstRecord)
            members[leadID] = lead
        }
        for tabID in order.dropFirst().reversed() {
            takeOutOfSplit(tabID, splitID: id)
        }
    }

    /// Divider moves: the same tabs in new places or shares (anything else, or a layout
    /// that couldn't be loaded again from its JSON, is ignored).
    public mutating func setSplitLayout(id: String, _ layout: SplitLayout) {
        guard let index = splits.firstIndex(where: { $0.id == id }),
              layout.tabIDs.sorted() == splits[index].layout.tabIDs.sorted(),
              SplitLayout(json: layout.json) != nil else { return }
        splits[index].layout = layout
    }

    /// Moves a pane within its split (`SplitLayout.moving`) and focuses it. False if the two
    /// aren't in one split, or nothing would move.
    @discardableResult
    public mutating func movePane(_ tabID: String, beside paneID: String, edge: SplitEdge) -> Bool {
        guard let split = split(containing: tabID),
              let layout = split.layout.moving(tabID, beside: paneID, edge: edge) else { return false }
        setSplitLayout(id: split.id, layout)
        setSplitFocus(id: split.id, tabID: tabID)
        return true
    }

    public mutating func setSplitFocus(id: String, tabID: String) {
        guard let index = splits.firstIndex(where: { $0.id == id }), splits[index].layout.contains(tabID) else { return }
        splits[index].focusedTabID = tabID
    }

    /// Takes `tabID` out of split `splitID`: it gets a row right after the split's (a lead
    /// hands the row to the next tab). A split left with one tab ends; that tab keeps the row.
    private mutating func takeOutOfSplit(_ tabID: String, splitID: String) {
        guard let index = splits.firstIndex(where: { $0.id == splitID }), let leadID = leadID(of: splitID),
              let remaining = splits[index].layout.removing(tabID) else { return }
        let nextFocus = splits[index].layout.neighbor(of: tabID, offset: 1) ?? splits[index].layout.neighbor(of: tabID, offset: -1)
        var leaving: TabRecord
        var row = leadID
        if tabID == leadID {
            guard let nextID = remaining.tabIDs.first(where: { members[$0] != nil }),
                  let next = members.removeValue(forKey: nextID), let lead = tab(id: leadID) else { return }
            leaving = lead
            replaceRow(leadID, with: next)
            row = nextID
        } else {
            guard let member = members.removeValue(forKey: tabID) else { return }
            leaving = member
        }
        leaving.splitID = nil
        if remaining.paneCount >= 2 {
            splits[index].layout = remaining
            if splits[index].focusedTabID == tabID { splits[index].focusedTabID = nextFocus }
        } else {
            splits.remove(at: index)
            setRowSplitID(row, to: nil)
        }
        insertRow(leaving, after: row)
    }

    /// Puts `record` in row `rowID`'s place (its section, folder and position).
    private mutating func replaceRow(_ rowID: String, with record: TabRecord) {
        func swap(_ rows: inout [TabRecord]) -> Bool {
            guard let index = rows.firstIndex(where: { $0.id == rowID }) else { return false }
            var record = record
            record.section = rows[index].section
            record.folderID = rows[index].folderID
            record.position = rows[index].position
            rows[index] = record
            return true
        }
        if !swap(&pinned) { _ = swap(&today) }
    }

    /// Adds `record` as a row right after row `rowID`, in its section and folder.
    private mutating func insertRow(_ record: TabRecord, after rowID: String) {
        var record = record
        guard let anchor = (pinned + today).first(where: { $0.id == rowID }) else {
            record.section = .today
            record.folderID = nil
            today.append(record)
            normalize()
            return
        }
        record.section = anchor.section
        record.folderID = anchor.folderID
        if anchor.section == .pinned {
            var siblings = items(inFolder: anchor.folderID)
            let index = (siblings.firstIndex(of: .tab(rowID)) ?? siblings.count - 1) + 1
            record.position = Int.max
            pinned.append(record)
            siblings.insert(.tab(record.id), at: min(index, siblings.count))
            place(siblings, in: anchor.folderID)
        } else {
            let index = (today.firstIndex { $0.id == rowID } ?? today.count - 1) + 1
            today.insert(record, at: min(index, today.count))
            normalize()
        }
    }

    private mutating func setRowSplitID(_ rowID: String, to splitID: String?) {
        if let index = pinned.firstIndex(where: { $0.id == rowID }) { pinned[index].splitID = splitID }
        if let index = today.firstIndex(where: { $0.id == rowID }) { today[index].splitID = splitID }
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
            favorites[index].splitID = nil  // a safety net: `move` refuses it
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
        syncMembers()
    }

    /// Members take their lead's section, folder and position; members without a lead,
    /// and splits without a lead, are dropped (only a bug could leave them).
    private mutating func syncMembers() {
        let leads = Dictionary((pinned + today).compactMap { tab in tab.splitID.map { ($0, tab) } },
                               uniquingKeysWith: { first, _ in first })
        for (id, member) in members {
            guard let splitID = member.splitID, let lead = leads[splitID] else {
                members[id] = nil
                continue
            }
            var copy = member
            copy.section = lead.section
            copy.folderID = lead.folderID
            copy.position = lead.position
            members[id] = copy
        }
        splits.removeAll { leads[$0.id] == nil }
    }

    private static func updated(_ tab: TabRecord, _ change: (inout TabRecord) -> Void) -> TabRecord {
        var copy = tab
        change(&copy)
        copy.id = tab.id
        copy.profileID = tab.profileID
        copy.section = tab.section
        copy.position = tab.position
        copy.folderID = tab.folderID
        copy.splitID = tab.splitID
        return copy
    }
}
