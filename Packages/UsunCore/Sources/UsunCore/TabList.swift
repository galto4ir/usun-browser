import Foundation

/// The Pinned and Today tabs of one window, in sidebar order. Positions are always
/// 0…n-1 within each section and every tab's `section` matches the array it is in.
public struct TabList: Equatable, Sendable {
    public private(set) var pinned: [TabRecord] = []
    public private(set) var today: [TabRecord] = []

    /// Archived tabs in `tabs` are ignored (they are not in the sidebar).
    public init(_ tabs: [TabRecord] = []) {
        pinned = tabs.filter { $0.section == .pinned }.sorted { $0.position < $1.position }
        today = tabs.filter { $0.section == .today }.sorted { $0.position < $1.position }
        renumber()
    }

    /// Every tab in sidebar order: Pinned, then Today.
    public var all: [TabRecord] { pinned + today }

    public var isEmpty: Bool { pinned.isEmpty && today.isEmpty }

    public func tab(id: String) -> TabRecord? {
        pinned.first { $0.id == id } ?? today.first { $0.id == id }
    }

    public func contains(id: String) -> Bool {
        tab(id: id) != nil
    }

    /// Adds a tab to Today: at the end, or next to the tab that opened it (`afterID`).
    /// Opened from a Today tab, it goes right after that tab; opened from a pinned tab, it
    /// goes to the top of Today (new tabs are never pinned). A tab whose id is already in
    /// the list is ignored.
    public mutating func add(_ tab: TabRecord, after afterID: String? = nil) {
        guard !contains(id: tab.id) else { return }
        var tab = tab
        if let afterID, let anchor = self.tab(id: afterID) {
            tab.section = .today
            insert(tab, at: anchor.section == .pinned ? 0 : anchor.position + 1)
        } else {
            tab.section = .today
            today.append(tab)
        }
        renumber()
    }

    @discardableResult
    public mutating func remove(id: String) -> TabRecord? {
        if let index = pinned.firstIndex(where: { $0.id == id }) {
            let tab = pinned.remove(at: index)
            renumber()
            return tab
        }
        if let index = today.firstIndex(where: { $0.id == id }) {
            let tab = today.remove(at: index)
            renumber()
            return tab
        }
        return nil
    }

    /// Moves a tab so it ends up at `index` in `section` (clamped to the valid range).
    public mutating func move(id: String, to section: TabSection, index: Int) {
        precondition(section != .archived, "archived tabs are not in a TabList")
        guard var tab = remove(id: id) else { return }
        tab.section = section
        insert(tab, at: index)
        renumber()
    }

    /// Changes a tab's content (URL, titles, dates). Its id, profile, section and position stay.
    public mutating func update(id: String, _ change: (inout TabRecord) -> Void) {
        if let index = pinned.firstIndex(where: { $0.id == id }) {
            pinned[index] = Self.updated(pinned[index], change)
        } else if let index = today.firstIndex(where: { $0.id == id }) {
            today[index] = Self.updated(today[index], change)
        }
    }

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

    private mutating func insert(_ tab: TabRecord, at index: Int) {
        if tab.section == .pinned {
            pinned.insert(tab, at: min(max(index, 0), pinned.count))
        } else {
            today.insert(tab, at: min(max(index, 0), today.count))
        }
    }

    private mutating func renumber() {
        for index in pinned.indices {
            pinned[index].position = index
            pinned[index].section = .pinned
        }
        for index in today.indices {
            today[index].position = index
            today[index].section = .today
        }
    }

    private static func updated(_ tab: TabRecord, _ change: (inout TabRecord) -> Void) -> TabRecord {
        var copy = tab
        change(&copy)
        copy.id = tab.id
        copy.profileID = tab.profileID
        copy.section = tab.section
        copy.position = tab.position
        return copy
    }
}
