import XCTest
@testable import UsunCore

/// Favorites, Pinned and folders are the same in every window of a profile; Today is each
/// window's own (`TabList.shared`, `TabList.adopting`).
final class TabListSharedTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func tab(_ id: String, _ section: TabSection = .today, _ position: Int = 0, in folder: String? = nil,
                     url: String? = nil, title: String = "", split: String? = nil) -> TabRecord {
        TabRecord(id: id, profileID: "personal", section: section, position: position, folderID: folder,
                  url: url ?? "https://example.com/\(id)", title: title, lastActive: t0, created: t0, splitID: split)
    }

    private let folder = FolderRecord(id: "F", profileID: "personal", title: "Folder", position: 1)

    /// Favorite x; Pinned p, [F: f]; and the given Today tabs.
    private func window(_ today: String...) -> TabList {
        TabList([tab("x", .favorite), tab("p", .pinned, 0), tab("f", .pinned, 0, in: "F")]
            + today.enumerated().map { tab($0.element, .today, $0.offset) }, folders: [folder])
    }

    func testANewWindowGetsTheLinksButNotTheTodayTabs() {
        let new = TabList().adopting(window("a", "b").shared)
        XCTAssertEqual(new.favorites.map(\.id), ["x"])
        XCTAssertEqual(new.pinned.map(\.id), ["p", "f"])
        XCTAssertEqual(new.tab(id: "f")?.folderID, "F")
        XCTAssertEqual(new.today, [])
    }

    func testAddingRenamingAndMovingReachTheOtherWindowAndTodayStays() {
        var one = window("a")
        let two = window("b", "c")
        one.move(id: "a", to: .pinned, index: 0)
        one.renameFolder(id: "F", to: "Work")
        one.moveTab(id: "p", toFolder: "F", index: 0)
        one.update(id: "x") { $0.customTitle = "Mail" }
        let result = two.adopting(one.shared)
        XCTAssertEqual(result.pinnedTree, one.pinnedTree)
        XCTAssertEqual(result.folder(id: "F")?.title, "Work")
        XCTAssertEqual(result.tab(id: "x")?.customTitle, "Mail")
        XCTAssertEqual(result.today.map(\.id), ["b", "c"])
        XCTAssertTrue(result.sharesSameItems(as: one))
        XCTAssertEqual(result.adopting(one.shared), result, "adopting again changes nothing")
    }

    func testEachWindowKeepsItsOwnPageInALink() {
        var one = window()
        one.update(id: "p") { $0.url = "https://example.com/elsewhere"; $0.title = "Elsewhere" }
        let result = window().adopting(one.shared, keepingOpen: ["p"])
        XCTAssertEqual(result.tab(id: "p")?.url, "https://example.com/p")
        XCTAssertEqual(window().adopting(one.shared).tab(id: "p")?.url, "https://example.com/p", "not loaded either")
    }

    func testATitleFollowsForTheSamePageAndABlankLinkGetsItsAddress() {
        var one = window()
        one.update(id: "p") { $0.title = "Page P" }
        XCTAssertEqual(window().adopting(one.shared).tab(id: "p")?.title, "Page P")

        let blank = TabList([tab("p", .pinned, url: "about:blank")])
        XCTAssertEqual(blank.adopting(one.shared).tab(id: "p")?.url, "https://example.com/p")
    }

    func testARemovedLinkGoesUnlessItsPageIsOpenHere() {
        var one = window()
        one.remove(id: "p")
        XCTAssertFalse(window("a").adopting(one.shared).contains(id: "p"))
        let open = window("a").adopting(one.shared, keepingOpen: ["p"])
        XCTAssertEqual(open.today.map(\.id), ["p", "a"], "an open page is never lost: it goes to the top of Today")
        XCTAssertEqual(open.pinned.map(\.id), ["f"])
    }

    func testADeletedFolderKeepsItsOpenPages() {
        var one = window()
        one.removeFolder(id: "F")
        let open = window().adopting(one.shared, keepingOpen: ["f"])
        XCTAssertEqual(open.folders, [])
        XCTAssertEqual(open.today.map(\.id), ["f"])
        XCTAssertNil(open.today.first?.folderID)
    }

    func testAPageKeptInTodayGoesBackWhenItIsPinnedAgain() {
        var one = window()
        one.move(id: "p", to: .today, index: 0)
        var two = window("a").adopting(one.shared, keepingOpen: ["p"])
        one.togglePinForTest("p")
        two = two.adopting(one.shared, keepingOpen: ["p"])
        XCTAssertEqual(two.today.map(\.id), ["a"])
        XCTAssertEqual(two.tab(id: "p")?.section, .pinned)
        XCTAssertEqual(two.all.filter { $0.id == "p" }.count, 1)
    }

    func testSplitsArePartOfTheirSection() {
        var one = window("a", "b", "c")
        one.move(id: "a", to: .pinned, index: 0)
        one.insert("b", beside: "a", edge: .right)
        var two = window("m", "n")
        two.insert("n", beside: "m", edge: .right)
        let result = two.adopting(one.shared)
        XCTAssertEqual(result.split(containing: "a")?.layout.tabIDs, ["a", "b"])
        XCTAssertEqual(result.split(containing: "m")?.layout.tabIDs, ["m", "n"], "this window's Today split stays")
        XCTAssertFalse(result.contains(id: "c"))

        // Unpinned elsewhere, open here: the split goes to this window's Today whole.
        one.move(id: "a", to: .today, index: 0)
        let kept = result.adopting(one.shared, keepingOpen: ["a", "b"])
        XCTAssertEqual(kept.split(containing: "a")?.layout.tabIDs, ["a", "b"])
        XCTAssertEqual(kept.today.count, 2)
    }

    func testTheFocusedPaneIsEachWindowsOwn() throws {
        var one = window("a", "b")
        one.move(id: "a", to: .pinned, index: 0)
        one.insert("b", beside: "a", edge: .right)
        var two = TabList().adopting(one.shared)
        let id = try XCTUnwrap(two.split(containing: "a")?.id)
        two.setSplitFocus(id: id, tabID: "a")
        XCTAssertTrue(one.sharesSameItems(as: two))
        XCTAssertEqual(two.adopting(one.shared).split(id: id)?.focusedTabID, "a")
    }

    func testTodayAndLastUseAreNotSharedChanges() {
        var one = window("a")
        let before = one
        one.remove(id: "a")
        one.update(id: "p") { $0.lastActive = Date(timeIntervalSinceReferenceDate: 900_000_000) }
        XCTAssertTrue(one.sharesSameItems(as: before))
        one.toggleFolder(id: "F")
        XCTAssertFalse(one.sharesSameItems(as: before))
    }
}

private extension TabList {
    mutating func togglePinForTest(_ id: String) { move(id: id, to: .pinned, index: 0) }
}
