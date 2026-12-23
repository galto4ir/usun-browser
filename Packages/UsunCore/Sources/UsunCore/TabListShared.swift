import Foundation

/// The part of a profile's sidebar that every window shows: Favorites, Pinned, folders,
/// and the splits among them. Today is each window's own.
public struct SharedSidebar: Equatable, Sendable {
    /// Favorites and pinned tabs (a split's tabs too), in order.
    public var tabs: [TabRecord]
    public var folders: [FolderRecord]
    public var splits: [SplitRecord]

    public init(tabs: [TabRecord] = [], folders: [FolderRecord] = [], splits: [SplitRecord] = []) {
        self.tabs = tabs
        self.folders = folders
        self.splits = splits
    }
}

extension TabList {
    public var shared: SharedSidebar {
        let tabs = all.filter { $0.section != .today }
        let splitIDs = Set(tabs.compactMap(\.splitID))
        return SharedSidebar(tabs: tabs, folders: folders, splits: splits.filter { splitIDs.contains($0.id) })
    }

    /// Whether `other` has the same shared items: when tabs were last used and which pane
    /// of a split has the focus don't count, they are each window's own.
    public func sharesSameItems(as other: TabList) -> Bool {
        func items(_ list: TabList) -> SharedSidebar {
            var shared = list.shared
            for index in shared.tabs.indices { shared.tabs[index].lastActive = .distantPast }
            for index in shared.splits.indices { shared.splits[index].focusedTabID = nil }
            return shared
        }
        return items(self) == items(other)
    }

    /// This window's list with another window's shared items. Today stays, and so does the
    /// page this window has in each link. A link that is gone from `shared` goes here too,
    /// unless its page is open in this window (`open`, tab ids): then it moves to the top
    /// of Today, so no window ever closes another's page.
    public func adopting(_ shared: SharedSidebar, keepingOpen open: Set<String> = []) -> TabList {
        let sharedIDs = Set(shared.tabs.map(\.id))
        let sharedSplitIDs = Set(shared.splits.map(\.id))
        var tabs = shared.tabs.map { incoming -> TabRecord in
            guard let mine = tab(id: incoming.id) else { return incoming }
            var merged = incoming
            merged.lastActive = mine.lastActive
            let isOpen = open.contains(mine.id)
            let isBlank = mine.url.isEmpty || mine.url == "about:blank"
            if isOpen || !isBlank {
                merged.url = mine.url
                if isOpen || mine.url != incoming.url || incoming.title.isEmpty { merged.title = mine.title }
            }
            return merged
        }
        let kept = all.filter { $0.section != .today && !sharedIDs.contains($0.id) && open.contains($0.id) }
        let mine = all.filter { $0.section == .today && !sharedIDs.contains($0.id) }
        for (position, tab) in (kept + mine).enumerated() {
            var tab = tab
            tab.section = .today
            tab.folderID = nil
            tab.position = position
            if let split = tab.splitID, sharedSplitIDs.contains(split) { tab.splitID = nil }
            tabs.append(tab)
        }
        let splits = shared.splits.map { incoming -> SplitRecord in
            var merged = incoming
            if let focused = split(id: incoming.id)?.focusedTabID, incoming.layout.contains(focused) {
                merged.focusedTabID = focused
            }
            return merged
        } + self.splits.filter { !sharedSplitIDs.contains($0.id) }
        return TabList(tabs, folders: shared.folders, splits: splits)
    }
}
