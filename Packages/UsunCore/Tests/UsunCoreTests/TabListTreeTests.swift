import XCTest
@testable import UsunCore

/// Favorites, the Pinned tree (tabs and nested folders) and Today.
final class TabListTreeTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func tab(_ id: String, _ section: TabSection = .today, _ position: Int = 0, in folder: String? = nil) -> TabRecord {
        TabRecord(id: id, profileID: "personal", section: section, position: position, folderID: folder,
                  url: "https://example.com/\(id)", lastActive: t0, created: t0)
    }

    private func folder(_ id: String, in parent: String? = nil, _ position: Int = 0, open: Bool = true) -> FolderRecord {
        FolderRecord(id: id, profileID: "personal", parentID: parent, title: "Folder \(id)", position: position, isOpen: open)
    }

    /// The Pinned tree as text: "a", "[F: a b [G: c]]".
    private func describe(_ nodes: [PinnedNode]) -> String {
        nodes.map { node in
            switch node {
            case .tab(let tab): return tab.id
            case .folder(let folder, let children):
                return children.isEmpty ? "[\(folder.id):]" : "[\(folder.id): \(describe(children))]"
            }
        }.joined(separator: " ")
    }

    /// Positions are 0…n-1 within favorites, Today and each Pinned parent (tabs and folders together).
    private func assertPositionsAreDense(_ list: TabList, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(list.favorites.map(\.position), Array(list.favorites.indices), file: file, line: line)
        XCTAssertEqual(list.today.map(\.position), Array(list.today.indices), file: file, line: line)
        XCTAssertTrue(list.favorites.allSatisfy { $0.section == .favorite && $0.folderID == nil }, file: file, line: line)
        XCTAssertTrue(list.today.allSatisfy { $0.section == .today && $0.folderID == nil }, file: file, line: line)
        XCTAssertTrue(list.pinned.allSatisfy { $0.section == .pinned }, file: file, line: line)
        var parents: [String?] = [nil]
        parents += list.folders.map { Optional($0.id) }
        for parent in parents {
            let positions = list.pinned.filter { $0.folderID == parent }.map(\.position)
                + list.folders.filter { $0.parentID == parent }.map(\.position)
            XCTAssertEqual(positions.sorted(), Array(0..<positions.count), "parent \(parent ?? "top")", file: file, line: line)
        }
    }

    /// Favorites x, y; Pinned: p0, [F: f0 [G: g0]], p1; Today a, b.
    private func sample() -> TabList {
        TabList([
            tab("b", .today, 1), tab("a", .today, 0),
            tab("y", .favorite, 1), tab("x", .favorite, 0),
            tab("p1", .pinned, 2), tab("p0", .pinned, 0),
            tab("g0", .pinned, 0, in: "G"), tab("f0", .pinned, 0, in: "F"),
        ], folders: [folder("G", in: "F", 1), folder("F", in: nil, 1)])
    }

    func testBuildingFromRecordsAndFolders() {
        let list = sample()
        XCTAssertEqual(list.favorites.map(\.id), ["x", "y"])
        XCTAssertEqual(describe(list.pinnedTree), "p0 [F: f0 [G: g0]] p1")
        XCTAssertEqual(list.today.map(\.id), ["a", "b"])
        XCTAssertEqual(list.pinned.map(\.id), ["p0", "f0", "g0", "p1"], "pinned is depth-first")
        XCTAssertEqual(list.folders.map(\.id), ["F", "G"])
        XCTAssertEqual(list.all.map(\.id), ["x", "y", "p0", "f0", "g0", "p1", "a", "b"])
        XCTAssertEqual(list.items(inFolder: nil), [.tab("p0"), .folder("F"), .tab("p1")])
        XCTAssertEqual(list.items(inFolder: "F"), [.tab("f0"), .folder("G")])
        assertPositionsAreDense(list)
    }

    func testBuildingRepairsBrokenFolderReferences() {
        let list = TabList([
            tab("lost", .pinned, 0, in: "missing"), tab("t", .today, 0, in: "F"), tab("fav", .favorite, 0, in: "F"),
        ], folders: [
            folder("F"), folder("A", in: "B"), folder("B", in: "A"), folder("O", in: "nowhere"), folder("S", in: "S"),
        ])
        XCTAssertNil(list.tab(id: "lost")?.folderID, "a tab in a missing folder goes to the top level")
        XCTAssertNil(list.tab(id: "t")?.folderID, "only pinned tabs have a folder")
        XCTAssertNil(list.tab(id: "fav")?.folderID)
        XCTAssertNil(list.folder(id: "O")?.parentID)
        XCTAssertNil(list.folder(id: "S")?.parentID, "a folder is not its own parent")
        XCTAssertEqual(Set(list.folders.map(\.id)), ["F", "A", "B", "O", "S"], "a cycle is broken, nothing is lost")
        XCTAssertTrue(list.folder(id: "A")?.parentID == nil || list.folder(id: "B")?.parentID == nil)
        assertPositionsAreDense(list)
    }

    func testAddingFoldersAtTheTopAndInsideAFolderAndRenaming() {
        var list = sample()
        XCTAssertTrue(list.addFolder(folder("N")))
        XCTAssertEqual(describe(list.pinnedTree), "[N:] p0 [F: f0 [G: g0]] p1", "a new folder goes to the top of Pinned")
        XCTAssertTrue(list.addFolder(folder("M"), inFolder: "G"))
        XCTAssertEqual(describe(list.pinnedTree), "[N:] p0 [F: f0 [G: [M:] g0]] p1")
        XCTAssertTrue(list.addFolder(folder("L"), inFolder: "F", at: 99))
        XCTAssertEqual(describe(list.pinnedTree), "[N:] p0 [F: f0 [G: [M:] g0] [L:]] p1")
        XCTAssertFalse(list.addFolder(folder("N")), "an id that is taken")
        XCTAssertFalse(list.addFolder(folder("Q"), inFolder: "missing"))
        XCTAssertNil(list.folder(id: "Q"))

        list.renameFolder(id: "M", to: "Mail")
        XCTAssertEqual(list.folder(id: "M")?.title, "Mail")
        XCTAssertEqual(list.folder(id: "M")?.parentID, "G")
        assertPositionsAreDense(list)
    }

    func testTogglingAFolderOpen() {
        var list = sample()
        XCTAssertEqual(list.folder(id: "F")?.isOpen, true)
        list.toggleFolder(id: "F")
        XCTAssertEqual(list.folder(id: "F")?.isOpen, false)
        list.setFolder(id: "F", isOpen: true)
        XCTAssertEqual(list.folder(id: "F")?.isOpen, true)
        XCTAssertEqual(list.pinned.map(\.id), ["p0", "f0", "g0", "p1"])
    }

    func testMovingATabIntoAFolderAndOut() {
        var list = sample()
        XCTAssertTrue(list.moveTab(id: "a", toFolder: "G", index: 0))
        XCTAssertEqual(describe(list.pinnedTree), "p0 [F: f0 [G: a g0]] p1")
        XCTAssertEqual(list.tab(id: "a")?.section, .pinned)
        XCTAssertEqual(list.tab(id: "a")?.folderID, "G")
        XCTAssertEqual(list.today.map(\.id), ["b"])
        assertPositionsAreDense(list)

        XCTAssertTrue(list.moveTab(id: "g0", toFolder: nil, index: 1))
        XCTAssertEqual(describe(list.pinnedTree), "p0 g0 [F: f0 [G: a]] p1")
        XCTAssertNil(list.tab(id: "g0")?.folderID)

        XCTAssertTrue(list.moveTab(id: "p1", toFolder: "F", index: -3))
        XCTAssertEqual(describe(list.pinnedTree), "p0 g0 [F: p1 f0 [G: a]]")

        // Within one parent the index is where it ends up.
        XCTAssertTrue(list.moveTab(id: "p1", toFolder: "F", index: 1))
        XCTAssertEqual(describe(list.pinnedTree), "p0 g0 [F: f0 p1 [G: a]]")

        XCTAssertFalse(list.moveTab(id: "b", toFolder: "missing", index: 0))
        XCTAssertEqual(list.tab(id: "b")?.section, .today, "a refused move changes nothing")
        XCTAssertFalse(list.moveTab(id: "nope", toFolder: nil, index: 0))

        list.move(id: "a", to: .today, index: 0)
        XCTAssertEqual(list.today.map(\.id), ["a", "b"])
        XCTAssertNil(list.tab(id: "a")?.folderID, "leaving Pinned leaves the folder")
        assertPositionsAreDense(list)
    }

    func testMovingToFavoritesAndBack() {
        var list = sample()
        list.move(id: "f0", to: .favorite, index: 1)
        XCTAssertEqual(list.favorites.map(\.id), ["x", "f0", "y"])
        XCTAssertNil(list.tab(id: "f0")?.folderID)
        XCTAssertEqual(describe(list.pinnedTree), "p0 [F: [G: g0]] p1")
        assertPositionsAreDense(list)

        list.move(id: "f0", to: .pinned, index: 0)
        XCTAssertEqual(describe(list.pinnedTree), "f0 p0 [F: [G: g0]] p1", ".pinned means the top level")
        list.move(id: "x", to: .today, index: 99)
        XCTAssertEqual(list.favorites.map(\.id), ["y"])
        XCTAssertEqual(list.today.map(\.id), ["a", "b", "x"])
        assertPositionsAreDense(list)
    }

    func testMovingAFolderIntoAFolderButNeverIntoItself() {
        var list = sample()
        XCTAssertTrue(list.addFolder(folder("H"), inFolder: nil, at: 3))
        XCTAssertEqual(describe(list.pinnedTree), "p0 [F: f0 [G: g0]] p1 [H:]")

        XCTAssertTrue(list.moveFolder(id: "F", toFolder: "H", index: 0))
        XCTAssertEqual(describe(list.pinnedTree), "p0 p1 [H: [F: f0 [G: g0]]]")
        XCTAssertEqual(list.pinned.map(\.id), ["p0", "p1", "f0", "g0"])
        assertPositionsAreDense(list)

        XCTAssertFalse(list.moveFolder(id: "H", toFolder: "H", index: 0), "into itself")
        XCTAssertFalse(list.moveFolder(id: "H", toFolder: "G", index: 0), "into its own subfolder")
        XCTAssertFalse(list.moveFolder(id: "F", toFolder: "missing", index: 0))
        XCTAssertFalse(list.moveFolder(id: "missing", toFolder: nil, index: 0))
        XCTAssertEqual(describe(list.pinnedTree), "p0 p1 [H: [F: f0 [G: g0]]]")

        XCTAssertTrue(list.moveFolder(id: "G", toFolder: nil, index: 0))
        XCTAssertEqual(describe(list.pinnedTree), "[G: g0] p0 p1 [H: [F: f0]]")
        XCTAssertTrue(list.moveFolder(id: "G", toFolder: nil, index: 1), "within its parent")
        XCTAssertEqual(describe(list.pinnedTree), "p0 [G: g0] p1 [H: [F: f0]]")
        assertPositionsAreDense(list)
    }

    func testDeletingAFolderReturnsTheTabsItHeld() {
        var list = sample()
        XCTAssertEqual(list.removeFolder(id: "F"), ["f0", "g0"])
        XCTAssertEqual(describe(list.pinnedTree), "p0 p1")
        XCTAssertNil(list.folder(id: "G"), "subfolders go too")
        XCTAssertNil(list.tab(id: "g0"))
        XCTAssertEqual(list.removeFolder(id: "F"), [])
        assertPositionsAreDense(list)

        var empty = sample()
        XCTAssertTrue(empty.addFolder(folder("E")))
        XCTAssertEqual(empty.removeFolder(id: "E"), [])
        XCTAssertEqual(describe(empty.pinnedTree), "p0 [F: f0 [G: g0]] p1")
    }

    func testRemovingAndUpdatingATabInAFolder() {
        var list = sample()
        list.update(id: "g0") { tab in
            tab.title = "New"
            tab.folderID = nil
            tab.section = .today
        }
        XCTAssertEqual(list.tab(id: "g0")?.title, "New")
        XCTAssertEqual(list.tab(id: "g0")?.folderID, "G", "update doesn't move a tab")
        XCTAssertEqual(list.remove(id: "f0")?.id, "f0")
        XCTAssertEqual(describe(list.pinnedTree), "p0 [F: [G: g0]] p1")
        XCTAssertEqual(list.remove(id: "x")?.id, "x")
        XCTAssertEqual(list.favorites.map(\.id), ["y"])
        assertPositionsAreDense(list)
    }

    func testAddingATabNextToAFavoriteOrAFolderTabPutsItAtTheTopOfToday() {
        var list = sample()
        list.add(tab("n1"), after: "x")
        list.add(tab("n2"), after: "g0")
        XCTAssertEqual(list.today.map(\.id), ["n2", "n1", "a", "b"])
        XCTAssertNil(list.tab(id: "n2")?.folderID)
        list.add(tab("n3", .pinned, 0, in: "F"))
        XCTAssertEqual(list.tab(id: "n3")?.section, .today)
        XCTAssertNil(list.tab(id: "n3")?.folderID)
        assertPositionsAreDense(list)
    }

    func testShortcutOrderIsFavoritesThenPinnedDepthFirstThenToday() {
        var list = sample()
        list.toggleFolder(id: "F") // closed folders count too
        XCTAssertEqual(list.tab(forShortcut: 1)?.id, "x")
        XCTAssertEqual(list.tab(forShortcut: 2)?.id, "y")
        XCTAssertEqual(list.tab(forShortcut: 3)?.id, "p0")
        XCTAssertEqual(list.tab(forShortcut: 4)?.id, "f0")
        XCTAssertEqual(list.tab(forShortcut: 5)?.id, "g0")
        XCTAssertEqual(list.tab(forShortcut: 6)?.id, "p1")
        XCTAssertEqual(list.tab(forShortcut: 7)?.id, "a")
        XCTAssertEqual(list.tab(forShortcut: 8)?.id, "b")
        XCTAssertEqual(list.tab(forShortcut: 9)?.id, "b", "⌘9 is the last tab")
    }

    func testNeighborAcrossFavoritesFoldersAndToday() {
        let list = sample()
        XCTAssertEqual(list.neighbor(of: "y", offset: 1)?.id, "p0")
        XCTAssertEqual(list.neighbor(of: "p0", offset: 1)?.id, "f0")
        XCTAssertEqual(list.neighbor(of: "g0", offset: 1)?.id, "p1")
        XCTAssertEqual(list.neighbor(of: "x", offset: -1)?.id, "b")
        XCTAssertEqual(list.neighbor(of: "b", offset: 1)?.id, "x")
    }

    func testSelectionAfterRemovingAcrossFolders() {
        let list = sample()
        XCTAssertEqual(list.selectionAfterRemoving(id: "g0"), "p1")
        XCTAssertEqual(list.selectionAfterRemoving(id: "p0"), "f0")
        XCTAssertEqual(list.selectionAfterRemoving(id: "y"), "p0")
        XCTAssertEqual(list.selectionAfterRemoving(id: "b"), "a")
    }

    func testPositionsStayDenseThroughManyOperations() {
        var list = sample()
        var generator = SplitMix64(seed: 42)
        let tabIDs = ["x", "y", "p0", "p1", "f0", "g0", "a", "b"]
        let folderIDs = ["F", "G"]
        for _ in 0..<300 {
            let pick = Int(generator.next() % 4)
            let index = Int(generator.next() % 6) - 1
            let tabID = tabIDs[Int(generator.next() % UInt64(tabIDs.count))]
            let target: String? = generator.next() % 3 == 0 ? nil : folderIDs[Int(generator.next() % 2)]
            switch pick {
            case 0: list.moveTab(id: tabID, toFolder: target, index: index)
            case 1: list.moveFolder(id: folderIDs[Int(generator.next() % 2)], toFolder: target, index: index)
            case 2: list.move(id: tabID, to: [.favorite, .today][Int(generator.next() % 2)], index: index)
            default: list.move(id: tabID, to: .pinned, index: index)
            }
            assertPositionsAreDense(list)
            XCTAssertEqual(Set(list.all.map(\.id)), Set(tabIDs), "no tab is lost or duplicated")
            XCTAssertEqual(list.all.count, tabIDs.count)
            XCTAssertEqual(Set(list.folders.map(\.id)), Set(folderIDs))
        }
    }
}
