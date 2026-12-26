import XCTest
@testable import UsunCore

final class TabListSplitTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func tab(_ id: String, _ section: TabSection = .today, _ position: Int = 0,
                     in folder: String? = nil, split: String? = nil) -> TabRecord {
        TabRecord(id: id, profileID: "personal", section: section, position: position, folderID: folder,
                  url: "https://example.com/\(id)", lastActive: t0, created: t0, splitID: split)
    }

    /// Today a, b, c, d; Pinned p0, [F: f0].
    private func sample() -> TabList {
        TabList([
            tab("a", .today, 0), tab("b", .today, 1), tab("c", .today, 2), tab("d", .today, 3),
            tab("p0", .pinned, 0), tab("f0", .pinned, 0, in: "F"), tab("fav", .favorite, 0),
        ], folders: [FolderRecord(id: "F", profileID: "personal", title: "F", position: 1)])
    }

    /// Every tab of a split has its split's id, the lead's section, folder and position;
    /// rows are dense; `all` lists each tab once.
    private func assertConsistent(_ list: TabList, file: StaticString = #filePath, line: UInt = #line) {
        let ids = list.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "a tab listed twice", file: file, line: line)
        for split in list.splits {
            let tabs = split.layout.tabIDs.compactMap { list.tab(id: $0) }
            XCTAssertEqual(tabs.count, split.layout.paneCount, file: file, line: line)
            XCTAssertGreaterThanOrEqual(tabs.count, 2, file: file, line: line)
            XCTAssertTrue(tabs.allSatisfy { $0.splitID == split.id }, file: file, line: line)
            XCTAssertEqual(Set(tabs.map(\.section)).count, 1, file: file, line: line)
            XCTAssertEqual(Set(tabs.map(\.position)).count, 1, file: file, line: line)
            XCTAssertEqual(Set(tabs.map { $0.folderID ?? "" }).count, 1, file: file, line: line)
            XCTAssertEqual(list.slots.filter { $0.splitID == split.id }.count, 1, "one row per split", file: file, line: line)
        }
        XCTAssertEqual(list.today.map(\.position), Array(list.today.indices), file: file, line: line)
    }

    func testMovingAPaneWithinItsSplit() {
        // Stacked, as Facebook over Google: every edge of the other pane, and its own.
        for beside in ["a", "c"] {
            for (edge, axis, order) in [(SplitEdge.left, SplitAxis.row, ["c", "a"]), (.right, .row, ["a", "c"]),
                                        (.top, .column, ["c", "a"])] {
                var list = sample()
                XCTAssertTrue(list.insert("c", beside: "a", edge: .bottom))
                XCTAssertTrue(list.movePane("c", beside: beside, edge: edge))
                let split = list.split(containing: "c")
                XCTAssertEqual(split?.layout, .split(axis, order.map { .pane($0) }, [0.5, 0.5]))
                XCTAssertEqual(split?.focusedTabID, "c")
                assertConsistent(list)
                // Loaded again from what is saved, it is the same.
                let loaded = TabList(list.all, folders: list.folders, splits: list.splits)
                XCTAssertEqual(loaded.split(containing: "c")?.layout, split?.layout)
            }
            var list = sample()
            list.insert("c", beside: "a", edge: .bottom)
            let before = list
            XCTAssertFalse(list.movePane("c", beside: beside, edge: .bottom), "already there")
            XCTAssertFalse(list.movePane("c", beside: "b", edge: .left), "not in the split")
            XCTAssertFalse(list.movePane("b", beside: "b", edge: .left), "in no split")
            XCTAssertEqual(list, before)
        }
    }

    func testArrangements() {
        let four = SplitLayout.row(["a", "b", "c", "d"])!
        XCTAssertEqual(four.arrangement, .sideBySide)
        for arrangement in SplitLayout.Arrangement.allCases {
            let layout = four.arranged(arrangement)
            XCTAssertEqual(layout?.arrangement, arrangement)
            XCTAssertEqual(layout?.tabIDs, four.tabIDs)
            XCTAssertNotNil(layout.flatMap { SplitLayout(json: $0.json) }, "it can be saved")
        }
        XCTAssertEqual(four.arranged(.grid), .split(.column, [
            .split(.row, [.pane("a"), .pane("b")], [0.5, 0.5]), .split(.row, [.pane("c"), .pane("d")], [0.5, 0.5]),
        ], [0.5, 0.5]))
        XCTAssertEqual(SplitLayout.row(["a", "b", "c"])!.arranged(.grid), .split(.column, [
            .split(.row, [.pane("a"), .pane("b")], [0.5, 0.5]), .pane("c"),
        ], [0.5, 0.5]))
        XCTAssertNil(SplitLayout.row(["a", "b"])!.arranged(.grid))
        XCTAssertNil(SplitLayout.pane("a").arranged(.stacked))
        XCTAssertNil(SplitLayout.split(.row, [.pane("a"), four.arranged(.stacked)!], [0.5, 0.5]).arrangement)
    }

    func testMovingAPaneAmongSeveral() {
        var list = sample()
        list.insert("b", beside: "a", edge: .right)
        list.insert("c", beside: "b", edge: .bottom)  // a | (b / c)
        XCTAssertTrue(list.movePane("c", beside: "c", edge: .top))
        guard case .split(.column, let rows, _)? = list.split(containing: "a")?.layout else { return XCTFail("not stacked") }
        XCTAssertEqual(rows.map(\.tabIDs), [["c"], ["a", "b"]])
        XCTAssertTrue(list.movePane("c", beside: "a", edge: .left))
        guard case .split(.row, let columns, let shares)? = list.split(containing: "a")?.layout else { return XCTFail("not a row") }
        XCTAssertEqual(columns, [.pane("c"), .pane("a"), .pane("b")])
        XCTAssertEqual(shares.reduce(0, +), 1, accuracy: 0.0001)
        assertConsistent(list)
    }

    func testSplittingTwoTabsMakesOneRow() {
        var list = sample()
        XCTAssertTrue(list.insert("c", beside: "a", edge: .right))
        XCTAssertEqual(list.today.map(\.id), ["a", "b", "d"], "c left its row; a's row is the split")
        let split = list.split(containing: "c")
        XCTAssertEqual(split?.layout.tabIDs, ["a", "c"])
        XCTAssertEqual(split?.focusedTabID, "c")
        XCTAssertEqual(list.split(containing: "a"), split)
        XCTAssertEqual(list.all.map(\.id), ["fav", "p0", "f0", "a", "c", "b", "d"])
        assertConsistent(list)
    }

    func testRowIDIsTheLeadForASplitsTabsElseTheTabItself() {
        var list = sample()
        XCTAssertTrue(list.insert("c", beside: "a", edge: .right))
        XCTAssertEqual(list.rowID(of: "c"), "a", "a member's row is its lead")
        XCTAssertEqual(list.rowID(of: "a"), "a", "the lead is its own row")
        XCTAssertEqual(list.rowID(of: "b"), "b", "a lone tab is its own row")
        XCTAssertEqual(list.rowID(of: "nope"), "nope", "an unknown id is returned as is")
    }

    func testFavoritesTheSameTabAndAFullSplitAreRefused() {
        var list = sample()
        XCTAssertFalse(list.insert("fav", beside: "a", edge: .right))
        XCTAssertFalse(list.insert("a", beside: "fav", edge: .right))
        XCTAssertFalse(list.insert("a", beside: "a", edge: .right))
        XCTAssertFalse(list.insert("zz", beside: "a", edge: .right))
        XCTAssertTrue(list.insert("b", beside: "a", edge: .right))
        XCTAssertTrue(list.insert("c", beside: "b", edge: .bottom))
        XCTAssertTrue(list.insert("d", beside: "c", edge: .right))
        XCTAssertFalse(list.insert("p0", beside: "a", edge: .left), "4 panes")
        XCTAssertFalse(list.insert("b", beside: "a", edge: .left), "already in that split")
        assertConsistent(list)
    }

    func testAPinnedSplitInAFolderMovesAsOne() {
        var list = sample()
        XCTAssertTrue(list.insert("a", beside: "f0", edge: .right))
        XCTAssertEqual(list.tab(id: "a")?.section, .pinned)
        XCTAssertEqual(list.tab(id: "a")?.folderID, "F")
        XCTAssertEqual(list.items(inFolder: "F"), [.tab("f0")], "one row")
        // Moving the row (by any of its tabs) moves the split.
        list.moveTab(id: "a", toFolder: nil, index: 0)
        XCTAssertEqual(list.items(inFolder: nil).first, .tab("f0"))
        XCTAssertNil(list.tab(id: "a")?.folderID)
        list.move(id: "f0", to: .today, index: 0)
        XCTAssertEqual(list.tab(id: "a")?.section, .today)
        XCTAssertEqual(list.split(containing: "a")?.layout.tabIDs, ["f0", "a"])
        assertConsistent(list)
    }

    func testAddingToFavoritesIsRefusedForASplit() {
        var list = sample()
        list.insert("b", beside: "a", edge: .right)
        list.move(id: "b", to: .favorite, index: 0)
        XCTAssertNotEqual(list.tab(id: "b")?.section, .favorite)
        assertConsistent(list)
    }

    func testRemovingATabShrinksThenEndsTheSplit() {
        var list = sample()
        list.insert("b", beside: "a", edge: .right)
        list.insert("c", beside: "b", edge: .right)
        XCTAssertEqual(list.remove(id: "a")?.splitID, nil, "the removed record is no longer in a split")
        XCTAssertEqual(list.split(containing: "b")?.layout.tabIDs, ["b", "c"])
        XCTAssertEqual(list.today.count, 2, "the split's row (now led by another tab) and d")
        assertConsistent(list)
        list.remove(id: "c")
        XCTAssertTrue(list.splits.isEmpty)
        XCTAssertNil(list.tab(id: "b")?.splitID)
        XCTAssertEqual(list.today.map(\.id), ["b", "d"])
        assertConsistent(list)
    }

    func testRemoveFromSplitPutsTheTabRightAfterIt() {
        var list = sample()
        list.insert("c", beside: "a", edge: .right)
        list.insert("d", beside: "c", edge: .right)
        list.removeFromSplit("c")
        XCTAssertEqual(list.today.map(\.id), ["a", "c", "b"])
        XCTAssertEqual(list.split(containing: "a")?.layout.tabIDs, ["a", "d"])
        // Taking out the lead keeps the split's row where it was.
        list.removeFromSplit("a")
        XCTAssertTrue(list.splits.isEmpty)
        XCTAssertEqual(list.today.map(\.id), ["d", "a", "c", "b"])
        assertConsistent(list)
    }

    func testSeparateTabsKeepsReadingOrder() {
        var list = sample()
        list.insert("c", beside: "b", edge: .left)   // row(c b): b leads, c reads first
        list.insert("d", beside: "b", edge: .bottom)  // row(c column(b d))
        let id = list.split(containing: "b")!.id
        list.dissolveSplit(id: id)
        XCTAssertTrue(list.splits.isEmpty)
        XCTAssertEqual(list.today.map(\.id), ["a", "c", "b", "d"])
        XCTAssertTrue(list.all.allSatisfy { $0.splitID == nil })
        assertConsistent(list)
    }

    func testMovingATabFromOneSplitToAnother() {
        var list = sample()
        list.insert("b", beside: "a", edge: .right)
        list.insert("d", beside: "c", edge: .right)
        XCTAssertTrue(list.insert("b", beside: "d", edge: .bottom))
        XCTAssertNil(list.tab(id: "a")?.splitID, "a's split ended")
        XCTAssertEqual(list.split(containing: "b")?.layout.tabIDs, ["c", "d", "b"])
        assertConsistent(list)
    }

    func testFocusLayoutAndUpdates() {
        var list = sample()
        list.insert("b", beside: "a", edge: .right)
        let id = list.split(containing: "a")!.id
        list.setSplitFocus(id: id, tabID: "a")
        XCTAssertEqual(list.split(id: id)?.focusedTabID, "a")
        list.setSplitFocus(id: id, tabID: "zz")
        XCTAssertEqual(list.split(id: id)?.focusedTabID, "a", "not a pane: ignored")
        let wider = SplitLayout.split(.row, [.pane("a"), .pane("b")], [0.7, 0.3])
        list.setSplitLayout(id: id, wider)
        XCTAssertEqual(list.split(id: id)?.layout, wider)
        list.setSplitLayout(id: id, .split(.row, [.pane("a"), .pane("x")], [0.5, 0.5]))
        XCTAssertEqual(list.split(id: id)?.layout, wider, "other tabs: ignored")
        list.update(id: "b") { $0.title = "Bee"; $0.splitID = nil; $0.section = .pinned }
        XCTAssertEqual(list.tab(id: "b")?.title, "Bee")
        XCTAssertEqual(list.tab(id: "b")?.splitID, id, "update never changes the split")
        assertConsistent(list)
    }

    func testShortcutsNeighboursAndSelectionTreatASplitAsOneRow() {
        var list = sample()
        list.insert("b", beside: "a", edge: .right)    // focus b
        // Rows: fav, p0, f0, [a b], c, d
        XCTAssertEqual(list.tab(forShortcut: 4)?.id, "b", "the split's focused tab")
        XCTAssertEqual(list.tab(forShortcut: 5)?.id, "c")
        XCTAssertEqual(list.neighbor(of: "a", offset: 1)?.id, "c")
        XCTAssertEqual(list.neighbor(of: "c", offset: -1)?.id, "b")
        XCTAssertEqual(list.selectionAfterRemoving(id: "b"), "a", "the other pane")
        XCTAssertEqual(list.selectionAfterRemoving(id: "c"), "d")
    }

    func testSelectionAfterRemovingASplitIsTheRowPastIt() {
        var list = sample()
        list.insert("b", beside: "a", edge: .right)
        list.insert("d", beside: "c", edge: .right)
        // Rows: fav, p0, f0, [a b], [c d] (focus d)
        let first = list.split(containing: "a")!.id, last = list.split(containing: "c")!.id
        XCTAssertEqual(list.selectionAfterRemovingSplit(id: first), "d", "the next row's shown tab")
        XCTAssertEqual(list.selectionAfterRemovingSplit(id: last), "b", "else the row above's shown tab")
        XCTAssertNil(list.selectionAfterRemovingSplit(id: "nope"))

        var alone = TabList([tab("a"), tab("b", .today, 1)])
        alone.insert("b", beside: "a", edge: .right)
        XCTAssertNil(alone.selectionAfterRemovingSplit(id: alone.splits[0].id), "the split is the only row")
    }

    func testRemovingAFolderRemovesItsSplitsAndAllTheirTabs() {
        var list = sample()
        list.insert("a", beside: "f0", edge: .right)
        let removed = list.removeFolder(id: "F")
        XCTAssertEqual(Set(removed), ["f0", "a"])
        XCTAssertTrue(list.splits.isEmpty)
        XCTAssertNil(list.tab(id: "a"))
        assertConsistent(list)
    }

    func testLoadingRepairsSplits() {
        let good = SplitRecord(id: "s1", profileID: "personal", layout: .split(.row, [.pane("a"), .pane("gone"), .pane("b")], [0.3, 0.3, 0.4]),
                               focusedTabID: "gone")
        let lonely = SplitRecord(id: "s2", profileID: "personal", layout: .split(.row, [.pane("c"), .pane("x")], [0.5, 0.5]))
        let list = TabList([
            tab("a", .pinned, 0, split: "s1"), tab("b", .today, 3, split: "s1"), tab("extra", .today, 4, split: "s1"),
            tab("c", .today, 1, split: "s2"), tab("fav", .favorite, 0, split: "s1"), tab("u", .today, 2, split: "nope"),
        ], splits: [good, lonely])
        let split = list.split(id: "s1")
        XCTAssertEqual(split?.layout.tabIDs, ["a", "b", "extra"], "missing panes dropped, unlisted tabs added")
        XCTAssertEqual(split?.focusedTabID, "a")
        XCTAssertEqual(list.tab(id: "b")?.section, .pinned, "the lead (pinned first) decides the section")
        XCTAssertNil(list.split(id: "s2"), "a split of one tab ends")
        XCTAssertNil(list.tab(id: "c")?.splitID)
        XCTAssertNil(list.tab(id: "fav")?.splitID, "favorites are never in splits")
        XCTAssertNil(list.tab(id: "u")?.splitID)
        assertConsistent(list)
    }

    func testAllRoundTripsThroughTheStoreShape() {
        var list = sample()
        list.insert("c", beside: "a", edge: .bottom)
        let reloaded = TabList(list.all, folders: list.folders, splits: list.splits)
        XCTAssertEqual(reloaded.all.map(\.id), list.all.map(\.id))
        XCTAssertEqual(reloaded.splits, list.splits)
        XCTAssertNil(BrowserStore.splitProblem(list.splits, tabs: list.all, profileID: "personal"))
    }

    func testAStoredSplitOfOnePaneIsDropped() {
        let single = SplitRecord(id: "s1", profileID: "personal", layout: .pane("a"), focusedTabID: "a")
        let list = TabList([tab("a", .today, 0, split: "s1"), tab("b", .today, 1)], splits: [single])
        XCTAssertTrue(list.splits.isEmpty)
        XCTAssertNil(list.tab(id: "a")?.splitID)
        XCTAssertEqual(list.today.map(\.id), ["a", "b"])
        XCTAssertNil(BrowserStore.splitProblem(list.splits, tabs: list.all, profileID: "personal"))
        assertConsistent(list)
    }

    func testEveryOperationLeavesASaveableList() {
        func check(_ list: TabList, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertNil(BrowserStore.splitProblem(list.splits, tabs: list.all, profileID: "personal"), file: file, line: line)
            assertConsistent(list, file: file, line: line)
        }
        var list = sample()
        XCTAssertTrue(list.insert("b", beside: "a", edge: .right)); check(list)
        XCTAssertTrue(list.insert("c", beside: "b", edge: .bottom)); check(list)
        XCTAssertTrue(list.insert("p0", beside: "f0", edge: .left)); check(list)
        list.removeFromSplit("b"); check(list)
        list.removeFromSplit("a"); check(list)
        XCTAssertTrue(list.insert("d", beside: "c", edge: .right)); check(list)
        list.dissolveSplit(id: list.split(containing: "d")!.id); check(list)
        XCTAssertTrue(list.insert("d", beside: "c", edge: .right)); check(list)
        list.remove(id: "c"); check(list)
        XCTAssertNil(list.tab(id: "d")?.splitID)
        XCTAssertTrue(list.insert("a", beside: "d", edge: .top)); check(list)
        list.remove(id: "d"); check(list)
        _ = list.removeFolder(id: "F"); check(list)
        XCTAssertNil(list.tab(id: "p0"))
        XCTAssertTrue(list.splits.isEmpty)
    }

    func testLayoutsThatCouldNotBeLoadedAgainAreIgnored() {
        var list = sample()
        list.insert("b", beside: "a", edge: .right)
        let id = list.split(containing: "a")!.id
        let before = list.split(id: id)?.layout
        list.setSplitLayout(id: id, .split(.row, [.pane("a"), .pane("b")], [-5, 9]))
        XCTAssertEqual(list.split(id: id)?.layout, before, "negative share: ignored")
        list.setSplitLayout(id: id, .split(.row, [.split(.column, [.pane("a")], [1]), .pane("b")], [0.5, 0.5]))
        XCTAssertEqual(list.split(id: id)?.layout, before, "a split of one child: ignored")
        assertConsistent(list)
    }
}
