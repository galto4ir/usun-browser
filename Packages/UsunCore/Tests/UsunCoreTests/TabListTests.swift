import XCTest
@testable import UsunCore

final class TabListTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func tab(_ id: String, _ section: TabSection = .today, _ position: Int = 0) -> TabRecord {
        TabRecord(id: id, profileID: "personal", section: section, position: position,
                  url: "https://example.com/\(id)", lastActive: t0, created: t0)
    }

    private func ids(_ list: TabList) -> [String] { list.all.map(\.id) }

    func testInitPutsPinnedFirstAndRenumbers() {
        let list = TabList([tab("b", .today, 5), tab("p", .pinned, 3), tab("a", .today, 2)])
        XCTAssertEqual(ids(list), ["p", "a", "b"])
        XCTAssertEqual(list.pinned.map(\.position), [0])
        XCTAssertEqual(list.today.map(\.position), [0, 1])
    }

    func testInitIgnoresArchivedTabs() {
        XCTAssertEqual(ids(TabList([tab("x", .archived), tab("a")])), ["a"])
    }

    func testAddAppendsToToday() {
        var list = TabList([tab("a")])
        list.add(tab("x", .pinned))
        XCTAssertEqual(ids(list), ["a", "x"])
        XCTAssertEqual(list.tab(id: "x")?.section, .today)
        XCTAssertEqual(list.tab(id: "x")?.position, 1)
    }

    func testAddIgnoresATabThatIsAlreadyInTheList() {
        var list = TabList([tab("a", .today, 0), tab("b", .today, 1)])
        var again = tab("a")
        again.title = "Duplicate"
        list.add(again)
        list.add(again, after: "b")
        XCTAssertEqual(ids(list), ["a", "b"])
        XCTAssertEqual(list.tab(id: "a")?.title, "")
    }

    func testAddAfterATodayTabPutsTheTabNextToItsOpener() {
        var list = TabList([tab("p", .pinned, 0), tab("a", .today, 0), tab("b", .today, 1)])
        list.add(tab("x"), after: "a")
        list.add(tab("y"), after: "b")
        XCTAssertEqual(list.pinned.map(\.id), ["p"])
        XCTAssertEqual(list.today.map(\.id), ["a", "x", "b", "y"])
    }

    func testAddAfterAPinnedTabPutsTheTabAtTheTopOfToday() {
        var list = TabList([tab("p", .pinned, 0), tab("q", .pinned, 1), tab("a", .today, 0)])
        list.add(tab("x"), after: "q")
        list.add(tab("y"), after: "p")
        XCTAssertEqual(list.pinned.map(\.id), ["p", "q"])
        XCTAssertEqual(list.today.map(\.id), ["y", "x", "a"])
        XCTAssertEqual(list.today.map(\.position), [0, 1, 2])
        XCTAssertEqual(list.tab(id: "x")?.section, .today)
    }

    func testRemoveReturnsTheTabAndRenumbers() {
        var list = TabList([tab("a", .today, 0), tab("b", .today, 1), tab("c", .today, 2)])
        XCTAssertEqual(list.remove(id: "b")?.id, "b")
        XCTAssertNil(list.remove(id: "nope"))
        XCTAssertEqual(list.today.map(\.position), [0, 1])
    }

    func testMoveWithinAndAcrossSections() {
        var list = TabList([tab("a", .today, 0), tab("b", .today, 1), tab("c", .today, 2)])
        list.move(id: "c", to: .today, index: 0)
        XCTAssertEqual(ids(list), ["c", "a", "b"])
        list.move(id: "a", to: .pinned, index: 0)
        XCTAssertEqual(list.pinned.map(\.id), ["a"])
        XCTAssertEqual(list.today.map(\.id), ["c", "b"])
        XCTAssertEqual(list.tab(id: "a")?.section, .pinned)
    }

    func testMoveClampsTheIndex() {
        var list = TabList([tab("a", .today, 0), tab("b", .today, 1)])
        list.move(id: "a", to: .today, index: 99)
        XCTAssertEqual(ids(list), ["b", "a"])
        list.move(id: "a", to: .today, index: -5)
        XCTAssertEqual(ids(list), ["a", "b"])
    }

    func testUpdateChangesContentButNotPlace() {
        var list = TabList([tab("a", .today, 0), tab("b", .today, 1)])
        list.update(id: "b") { tab in
            tab.title = "New"
            tab.section = .pinned
            tab.position = 0
            tab.id = "zzz"
            tab.profileID = "other"
        }
        XCTAssertEqual(list.tab(id: "b")?.title, "New")
        XCTAssertEqual(list.tab(id: "b")?.section, .today)
        XCTAssertEqual(list.tab(id: "b")?.profileID, "personal")
        XCTAssertEqual(ids(list), ["a", "b"])
    }

    func testShortcutNumbersPickTabsOneToEightAndNineIsLast() {
        let ten = TabList((0..<10).map { tab("t\($0)", .today, $0) })
        XCTAssertEqual(ten.tab(forShortcut: 1)?.id, "t0")
        XCTAssertEqual(ten.tab(forShortcut: 8)?.id, "t7")
        XCTAssertEqual(ten.tab(forShortcut: 9)?.id, "t9")

        let three = TabList([tab("a", .pinned, 0), tab("b", .today, 0), tab("c", .today, 1)])
        XCTAssertEqual(three.tab(forShortcut: 1)?.id, "a")
        XCTAssertNil(three.tab(forShortcut: 5))
        XCTAssertEqual(three.tab(forShortcut: 9)?.id, "c")
        XCTAssertNil(three.tab(forShortcut: 0))
    }

    func testNeighborWrapsAround() {
        let list = TabList([tab("a", .pinned, 0), tab("b", .today, 0), tab("c", .today, 1)])
        XCTAssertEqual(list.neighbor(of: "a", offset: 1)?.id, "b")
        XCTAssertEqual(list.neighbor(of: "c", offset: 1)?.id, "a")
        XCTAssertEqual(list.neighbor(of: "a", offset: -1)?.id, "c")
        XCTAssertNil(list.neighbor(of: "nope", offset: 1))
    }

    func testSelectionAfterRemovingPrefersTheTabBelowThenAbove() {
        let list = TabList([tab("p", .pinned, 0), tab("a", .today, 0), tab("b", .today, 1)])
        XCTAssertEqual(list.selectionAfterRemoving(id: "p"), "a")
        XCTAssertEqual(list.selectionAfterRemoving(id: "a"), "b")
        XCTAssertEqual(list.selectionAfterRemoving(id: "b"), "a")
        XCTAssertNil(TabList([tab("only")]).selectionAfterRemoving(id: "only"))
    }
}
