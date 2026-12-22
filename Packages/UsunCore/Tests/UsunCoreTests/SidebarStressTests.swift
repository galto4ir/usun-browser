import XCTest
@testable import UsunCore

/// Thousands of random sidebar operations (seeded, so a failure repeats), each checked
/// against a simple model of nested lists written without looking at TabList's own rules.
final class SidebarStressTests: XCTestCase {
    /// SplitMix64: the same numbers on every run.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// The sidebar as plain nested lists.
    private final class Box {
        let item: TabListItem
        var children: [Box] = []
        var isOpen = true
        init(_ item: TabListItem) { self.item = item }
    }

    private final class Model {
        var favorites = Box(.folder("#favorites"))
        var pinned = Box(.folder("#pinned"))
        var today = Box(.folder("#today"))
        var roots: [Box] { [favorites, pinned, today] }

        /// The box, its parent and the section root it is under.
        func find(_ item: TabListItem) -> (box: Box, parent: Box, root: Box)? {
            func search(_ parent: Box, _ root: Box) -> (Box, Box, Box)? {
                for child in parent.children {
                    if child.item == item { return (child, parent, root) }
                    if let found = search(child, root) { return found }
                }
                return nil
            }
            return roots.lazy.compactMap { search($0, $0) }.first
        }

        func openAround(_ parent: Box) {
            for case .folder(let id) in [parent.item] where !id.hasPrefix("#") {
                parent.isOpen = true
                if let up = find(parent.item)?.parent { openAround(up) }
            }
        }

        /// Takes the box out and puts it before `anchor` in `parent` (nil: at the end).
        func put(_ box: Box, in parent: Box, before anchor: Box?) {
            find(box.item)?.parent.children.removeAll { $0 === box }
            let index = anchor.flatMap { a in parent.children.firstIndex { $0 === a } } ?? parent.children.count
            parent.children.insert(box, at: index)
        }

        func drop(_ item: TabListItem, at target: SidebarDropTarget) -> Bool {
            guard let source = find(item)?.box else { return false }
            var isFolder = false
            if case .folder = item { isFolder = true }
            func place(in parent: Box, root: Box, before anchor: Box?) -> Bool {
                if isFolder, parent !== pinned { return false }
                put(source, in: parent, before: anchor)
                return true
            }
            switch target {
            case .endOfFavorites: return place(in: favorites, root: favorites, before: nil)
            case .endOfPinned: return place(in: pinned, root: pinned, before: nil)
            case .endOfToday: return place(in: today, root: today, before: nil)
            case .topOfToday: return place(in: today, root: today, before: today.children.first { $0 !== source })
            case .beforeFavorite(let id):
                guard let row = find(.tab(id)), row.root === favorites, row.box !== source else { return false }
                return place(in: favorites, root: favorites, before: row.box)
            case .row(let rowItem, let zone):
                guard let row = find(rowItem), row.box !== source else { return false }
                if zone == .into || zone == .intoStart, case .folder = rowItem {
                    let first = row.box.children.first { $0 !== source }
                    guard place(in: row.box, root: pinned, before: zone == .into ? nil : first) else { return false }
                    openAround(row.box)
                    return true
                }
                let others = row.parent.children.filter { $0 !== source }
                guard let index = others.firstIndex(where: { $0 === row.box }) else { return false }
                let anchor = zone == .before ? row.box : (index + 1 < others.count ? others[index + 1] : nil)
                guard place(in: row.parent, root: row.root, before: anchor) else { return false }
                if case .tab = rowItem { openAround(row.parent) }
                return true
            }
        }

        var text: String {
            func write(_ box: Box) -> String {
                switch box.item {
                case .tab(let id): return id
                case .folder(let id): return "[\(id)\(box.isOpen ? "+" : "-") " + box.children.map(write).joined(separator: " ") + "]"
                }
            }
            return roots.map { $0.children.map(write).joined(separator: " ") }.joined(separator: " | ")
        }
    }

    private func text(_ list: TabList) -> String {
        func write(_ node: PinnedNode) -> String {
            switch node {
            case .tab(let tab): return tab.id
            case .folder(let folder, let children):
                return "[\(folder.id)\(folder.isOpen ? "+" : "-") " + children.map(write).joined(separator: " ") + "]"
            }
        }
        return [list.favorites.map(\.id).joined(separator: " "), list.pinnedTree.map(write).joined(separator: " "),
                list.today.map(\.id).joined(separator: " ")].joined(separator: " | ")
    }

    /// Every promise of TabList's description, on any list (splits included).
    private func problem(_ list: TabList) -> String? {
        let ids = list.all.map(\.id)
        if Set(ids).count != ids.count { return "a tab is listed twice" }
        if list.favorites.map(\.position) != Array(list.favorites.indices) { return "favorites' positions" }
        if list.today.map(\.position) != Array(list.today.indices) { return "today's positions" }
        let folderIDs = Set(list.folders.map(\.id))
        if folderIDs.count != list.folders.count { return "a folder is listed twice" }
        if list.folders.contains(where: { $0.parentID != nil }) { return "a folder is in a folder" }
        if list.pinned.contains(where: { $0.folderID.map { !folderIDs.contains($0) } ?? false }) { return "a tab is in no folder" }
        for parent in [nil] + list.folders.map({ Optional($0.id) }) {
            let positions = (list.pinned.filter { $0.folderID == parent }.map(\.position)
                + (parent == nil ? list.folders.map(\.position) : [])).sorted()
            if positions != Array(positions.indices) { return "positions in \(parent ?? "Pinned") are \(positions)" }
        }
        for split in list.splits {
            let tabs = list.tabs(inSplit: split.id)
            if tabs.count != split.layout.paneCount || !(2...4).contains(tabs.count) { return "split \(split.id) has \(tabs.count) tabs" }
            if Set(tabs.map { "\($0.section) \($0.folderID ?? "")" }).count != 1 { return "a split is in two places" }
        }
        return nil
    }

    private func randomTarget(_ items: [TabListItem], _ list: TabList, _ rng: inout Seeded) -> SidebarDropTarget {
        switch Int.random(in: 0..<12, using: &rng) {
        case 0: return .endOfPinned
        case 1: return .topOfToday
        case 2: return .endOfToday
        case 3: return .endOfFavorites
        case 4: return list.favorites.randomElement(using: &rng).map { .beforeFavorite($0.id) } ?? .endOfFavorites
        default:
            let row = items.randomElement(using: &rng)!
            let zones: [DropZone]
            if case .folder = row { zones = [.before, .into, .into, .intoStart, .after] } else { zones = [.before, .after] }
            return .row(row, zones.randomElement(using: &rng)!)
        }
    }

    private func tab(_ id: String) -> TabRecord {
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        return TabRecord(id: id, profileID: ProfileRecord.firstProfile.id, section: .today, position: 0,
                         url: "https://example.com/\(id)", lastActive: date, created: date)
    }

    /// Create, move, open, close and delete folders and tabs; TabList and the model
    /// must agree after every step.
    func testRandomOperationsMatchAPlainModel() {
        for seed in 1...12 as ClosedRange<UInt64> {
            var rng = Seeded(state: seed)
            var list = TabList()
            let model = Model()
            var made = 0
            for step in 0..<600 {
                let before = text(list)
                let items = list.all.map { TabListItem.tab($0.id) } + list.folders.map { .folder($0.id) }
                var action = ""
                switch Int.random(in: 0..<20, using: &rng) {
                case 0...2 where items.count < 45:
                    made += 1
                    action = "add t\(made)"
                    list.add(tab("t\(made)"))
                    model.today.children.append(Box(.tab("t\(made)")))
                case 3...4 where list.folders.count < 15:
                    made += 1
                    action = "add F\(made)"
                    XCTAssertTrue(list.addFolder(FolderRecord(id: "F\(made)", profileID: "p", title: "")))
                    model.pinned.children.insert(Box(.folder("F\(made)")), at: 0)
                case 5:
                    guard let id = list.folders.randomElement(using: &rng)?.id, let box = model.find(.folder(id)) else { continue }
                    action = "toggle \(id)"
                    list.toggleFolder(id: id)
                    box.box.isOpen.toggle()
                case 6 where step % 3 == 0:
                    guard let id = list.folders.randomElement(using: &rng)?.id, let found = model.find(.folder(id)) else { continue }
                    action = "delete \(id)"
                    let gone = list.removeFolder(id: id)
                    func tabs(_ box: Box) -> [String] {
                        if case .tab(let id) = box.item { return [id] }
                        return box.children.flatMap(tabs)
                    }
                    XCTAssertEqual(gone.sorted(), tabs(found.box).sorted(), "seed \(seed) step \(step) \(action)")
                    found.parent.children.removeAll { $0 === found.box }
                case 7:
                    guard let id = list.all.randomElement(using: &rng)?.id, let found = model.find(.tab(id)) else { continue }
                    action = "close \(id)"
                    list.remove(id: id)
                    found.parent.children.removeAll { $0 === found.box }
                default:
                    guard let item = items.randomElement(using: &rng) else { continue }
                    let target = randomTarget(items, list, &rng)
                    action = "drop \(item) at \(target)"
                    let would = list.wouldChange(dropping: item, at: target)
                    XCTAssertEqual(list.drop(item, at: target), model.drop(item, at: target), "seed \(seed) step \(step) \(action)\n\(before)")
                    XCTAssertEqual(would, text(list) != before, "the marker, seed \(seed) step \(step) \(action)\n\(before)")
                }
                let after = text(list)
                guard after == model.text, problem(list) == nil else {
                    return XCTFail("seed \(seed) step \(step) \(action)\nbefore   \(before)\ngot      \(after)\nexpected \(model.text)\n\(problem(list) ?? "")")
                }
            }
        }
    }

    /// The same with splits, saved to a database and loaded again on the way: nothing is
    /// lost, doubled or moved.
    func testRandomOperationsWithSplitsSurviveSavingAndLoading() throws {
        for seed in 1...6 as ClosedRange<UInt64> {
            var rng = Seeded(state: 1000 + seed)
            let store = try BrowserStore(database: Database(path: ":memory:"))
            _ = try store.profilesCreatingDefault()
            let profile = ProfileRecord.firstProfile.id
            var list = TabList()
            for index in 0..<30 { list.add(tab("t\(index)")) }
            for index in 0..<8 { list.addFolder(FolderRecord(id: "F\(index)", profileID: profile, title: "F\(index)")) }
            let everyTab = Set(list.all.map(\.id)), everyFolder = Set(list.folders.map(\.id))
            for step in 0..<400 {
                let items = list.all.map { TabListItem.tab($0.id) } + list.folders.map { .folder($0.id) }
                let ids = list.all.map(\.id)
                var action = ""
                switch Int.random(in: 0..<10, using: &rng) {
                case 0:
                    let a = ids.randomElement(using: &rng)!, b = ids.randomElement(using: &rng)!
                    action = "split \(a) beside \(b)"
                    list.insert(a, beside: b, edge: [.left, .right, .top, .bottom].randomElement(using: &rng)!)
                case 1:
                    let id = ids.randomElement(using: &rng)!
                    action = "take \(id) out"
                    list.removeFromSplit(id)
                default:
                    let item = items.randomElement(using: &rng)!, target = randomTarget(items, list, &rng)
                    action = "drop \(item) at \(target)"
                    let before = list
                    if !list.drop(item, at: target) { XCTAssertEqual(list, before, "a refused drop changed something") }
                }
                XCTAssertNil(problem(list), "seed \(seed) step \(step) \(action)")
                XCTAssertEqual(Set(list.all.map(\.id)), everyTab, "seed \(seed) step \(step) \(action)")
                XCTAssertEqual(Set(list.folders.map(\.id)), everyFolder, "seed \(seed) step \(step) \(action)")
                guard step % 20 == 0 else { continue }
                try store.replaceOpenTabs(profileID: profile, with: list.all, folders: list.folders, splits: list.splits)
                let loaded = TabList(try store.openTabs(profileID: profile), folders: try store.folders(profileID: profile),
                                     splits: try store.splits(profileID: profile))
                XCTAssertEqual(loaded.all.map { "\($0.id) \($0.section) \($0.folderID ?? "") \($0.position)" },
                               list.all.map { "\($0.id) \($0.section) \($0.folderID ?? "") \($0.position)" }, "seed \(seed) step \(step)")
                XCTAssertEqual(loaded.folders, list.folders, "seed \(seed) step \(step)")
            }
        }
    }

    /// Whatever folder references an old version or an import saved (deep, missing, in a
    /// circle), loading gives one level of folders with every tab still in its own.
    func testLoadingRandomNestedFoldersLosesNothing() {
        for seed in 1...300 as ClosedRange<UInt64> {
            var rng = Seeded(state: 5000 + seed)
            let folders = (0..<12).map { index in
                FolderRecord(id: "F\(index)", profileID: "p",
                             parentID: Int.random(in: 0..<4, using: &rng) == 0 ? nil : "F\(Int.random(in: 0..<14, using: &rng))",
                             title: "", position: Int.random(in: 0..<6, using: &rng))
            }
            let tabs = (0..<25).map { index in
                var tab = tab("t\(index)")
                tab.section = .pinned
                tab.folderID = Bool.random(using: &rng) ? "F\(Int.random(in: 0..<12, using: &rng))" : nil
                tab.position = Int.random(in: 0..<6, using: &rng)
                return tab
            }
            let list = TabList(tabs, folders: folders)
            XCTAssertNil(problem(list), "seed \(seed)")
            XCTAssertEqual(Set(list.folders.map(\.id)), Set(folders.map(\.id)), "seed \(seed)")
            XCTAssertEqual(Dictionary(uniqueKeysWithValues: list.all.map { ($0.id, $0.folderID) }),
                           Dictionary(uniqueKeysWithValues: tabs.map { ($0.id, $0.folderID) }), "seed \(seed)")
        }
    }

    /// 600 tabs and 100 folders: a move and the marker's check stay far
    /// below a frame's time (this is a debug build).
    func testABigSidebarStaysFast() {
        var rng = Seeded(state: 7)
        var list = TabList()
        for index in 0..<100 {
            list.addFolder(FolderRecord(id: "F\(index)", profileID: "p", title: ""))
        }
        for index in 0..<600 {
            list.add(tab("t\(index)"))
            if index % 4 != 0 { list.moveTab(id: "t\(index)", toFolder: "F\(index % 100)", index: 0) }
        }
        let items = list.all.map { TabListItem.tab($0.id) } + list.folders.map { .folder($0.id) }
        let start = Date()
        for _ in 0..<100 {
            let item = items.randomElement(using: &rng)!, target = randomTarget(items, list, &rng)
            _ = list.wouldChange(dropping: item, at: target)
            list.drop(item, at: target)
        }
        let each = Date().timeIntervalSince(start) / 100 * 1000
        print("big sidebar: \(String(format: "%.2f", each)) ms per checked drop")
        XCTAssertNil(problem(list))
        XCTAssertLessThan(each, 60)
    }

    // MARK: What the stress test and reading the code turned up

    func testADropBesideTheSelectedTabOfAClosedFolderOpensTheFolder() {
        var list = TabList([tab("a"), tab("b")])
        list.addFolder(FolderRecord(id: "F", profileID: "p", title: ""))
        list.drop(.tab("a"), at: .row(.folder("F"), .into))
        list.setFolder(id: "F", isOpen: false)
        XCTAssertTrue(list.drop(.tab("b"), at: .row(.tab("a"), .after)))
        XCTAssertEqual(text(list), " | [F+ a b] | ")
    }

    func testTheEndOfPinnedIsPastEmptyFolders() {
        var list = TabList([tab("a")])
        for id in ["F", "G", "H"] { list.addFolder(FolderRecord(id: id, profileID: "p", title: "")) }
        XCTAssertTrue(list.drop(.tab("a"), at: .endOfPinned))
        XCTAssertEqual(text(list), " | [H+ ] [G+ ] [F+ ] a | ")
    }

    func testNoMarkerWhereADropChangesNothing() {
        var list = TabList([tab("a"), tab("b"), tab("c")])
        list.addFolder(FolderRecord(id: "F", profileID: "p", title: ""))
        XCTAssertFalse(list.wouldChange(dropping: .tab("b"), at: .row(.tab("b"), .after)))
        XCTAssertFalse(list.wouldChange(dropping: .tab("b"), at: .row(.tab("a"), .after)))
        XCTAssertFalse(list.wouldChange(dropping: .tab("b"), at: .row(.tab("c"), .before)))
        XCTAssertTrue(list.wouldChange(dropping: .tab("b"), at: .row(.tab("a"), .before)))
        XCTAssertFalse(list.wouldChange(dropping: .folder("F"), at: .row(.tab("a"), .before)))
        XCTAssertFalse(list.wouldChange(dropping: .tab("some text"), at: .endOfPinned))
    }
}
