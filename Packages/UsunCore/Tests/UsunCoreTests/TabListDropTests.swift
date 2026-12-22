import XCTest
@testable import UsunCore

/// Sidebar drops: before or after a row, into a folder (at its end or its start).
final class TabListDropTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func tab(_ id: String, _ section: TabSection = .today, _ position: Int = 0, in folder: String? = nil) -> TabRecord {
        TabRecord(id: id, profileID: "personal", section: section, position: position, folderID: folder,
                  url: "https://example.com/\(id)", lastActive: t0, created: t0)
    }

    private func folder(_ id: String, in parent: String? = nil, _ position: Int = 0, open: Bool = true) -> FolderRecord {
        FolderRecord(id: id, profileID: "personal", parentID: parent, title: "Folder \(id)", position: position, isOpen: open)
    }

    private func describe(_ nodes: [PinnedNode]) -> String {
        nodes.map { node in
            switch node {
            case .tab(let tab): return tab.id
            case .folder(let folder, let children):
                return children.isEmpty ? "[\(folder.id):]" : "[\(folder.id): \(describe(children))]"
            }
        }.joined(separator: " ")
    }

    /// Favorites x, y; Pinned: p0 [F: f0] [G: g0] [H:] p1; Today a, b. H is empty.
    private func sample(gOpen: Bool = true) -> TabList {
        TabList([
            tab("b", .today, 1), tab("a", .today, 0),
            tab("y", .favorite, 1), tab("x", .favorite, 0),
            tab("p1", .pinned, 4), tab("p0", .pinned, 0),
            tab("g0", .pinned, 0, in: "G"), tab("f0", .pinned, 0, in: "F"),
        ], folders: [folder("H", in: nil, 3), folder("G", in: nil, 2, open: gOpen), folder("F", in: nil, 1)])
    }

    // MARK: Into a folder

    func testIntoAFolderGoesToItsEnd() {
        var list = sample()
        XCTAssertTrue(list.drop(.tab("a"), on: .folder("G"), zone: .into))
        XCTAssertEqual(describe(list.pinnedTree), "p0 [F: f0] [G: g0 a] [H:] p1")
        XCTAssertEqual(list.today.map(\.id), ["b"])
        XCTAssertTrue(list.drop(.tab("g0"), on: .folder("F"), zone: .into), "from one folder to another")
        XCTAssertEqual(describe(list.pinnedTree), "p0 [F: f0 g0] [G: a] [H:] p1")
    }

    func testIntoAnEmptyFolder() {
        var list = sample()
        XCTAssertTrue(list.drop(.tab("a"), on: .folder("H"), zone: .into))
        XCTAssertEqual(describe(list.pinnedTree), "p0 [F: f0] [G: g0] [H: a] p1")
    }

    func testIntoStartPutsItFirstInTheFolder() {
        var list = sample()
        XCTAssertTrue(list.drop(.tab("p1"), on: .folder("F"), zone: .intoStart))
        XCTAssertEqual(describe(list.pinnedTree), "p0 [F: p1 f0] [G: g0] [H:]")
    }

    func testIntoAClosedFolderOpensIt() {
        var list = sample(gOpen: false)
        XCTAssertTrue(list.drop(.tab("a"), on: .folder("G"), zone: .into))
        XCTAssertEqual(list.folder(id: "G")?.isOpen, true)
        XCTAssertEqual(describe(list.pinnedTree), "p0 [F: f0] [G: g0 a] [H:] p1")
    }

    func testAFolderNeverGoesIntoAFolder() {
        var list = sample()
        let before = list
        XCTAssertFalse(list.drop(.folder("F"), on: .folder("G"), zone: .into))
        XCTAssertFalse(list.drop(.folder("F"), on: .folder("G"), zone: .intoStart))
        XCTAssertFalse(list.drop(.folder("F"), on: .folder("F"), zone: .into))
        XCTAssertFalse(list.drop(.folder("F"), on: .tab("g0"), zone: .after))
        XCTAssertEqual(list, before)
    }

    // MARK: Before and after rows

    func testBesideATabInAFolderStaysInThatFolder() {
        var list = sample()
        XCTAssertTrue(list.drop(.tab("a"), on: .tab("g0"), zone: .after))
        XCTAssertEqual(describe(list.pinnedTree), "p0 [F: f0] [G: g0 a] [H:] p1")
        XCTAssertTrue(list.drop(.tab("p1"), on: .tab("g0"), zone: .before))
        XCTAssertEqual(describe(list.pinnedTree), "p0 [F: f0] [G: p1 g0 a] [H:]")
    }

    func testBesideAFolderGoesOutOfFolders() {
        var list = sample()
        XCTAssertTrue(list.drop(.tab("g0"), on: .folder("H"), zone: .after))
        XCTAssertEqual(describe(list.pinnedTree), "p0 [F: f0] [G:] [H:] g0 p1")
        XCTAssertTrue(list.drop(.tab("b"), on: .folder("G"), zone: .before))
        XCTAssertEqual(describe(list.pinnedTree), "p0 [F: f0] b [G:] [H:] g0 p1")
    }

    func testMovingDownWithinTheSameParentCountsTheGapItLeaves() {
        var list = sample()
        XCTAssertTrue(list.drop(.tab("p0"), on: .folder("G"), zone: .after))
        XCTAssertEqual(describe(list.pinnedTree), "[F: f0] [G: g0] p0 [H:] p1")
        XCTAssertTrue(list.drop(.tab("p0"), on: .tab("p1"), zone: .after))
        XCTAssertEqual(describe(list.pinnedTree), "[F: f0] [G: g0] [H:] p1 p0")
    }

    func testAFolderBesideTabsAndFolders() {
        var list = sample()
        XCTAssertTrue(list.drop(.folder("G"), on: .tab("p1"), zone: .after))
        XCTAssertEqual(describe(list.pinnedTree), "p0 [F: f0] [H:] p1 [G: g0]")
        XCTAssertTrue(list.drop(.folder("H"), on: .folder("F"), zone: .before))
        XCTAssertEqual(describe(list.pinnedTree), "p0 [H:] [F: f0] p1 [G: g0]")
    }

    func testTodayRowsTakeBeforeAndAfter() {
        var list = sample()
        XCTAssertTrue(list.drop(.tab("p0"), on: .tab("a"), zone: .after))
        XCTAssertEqual(list.today.map(\.id), ["a", "p0", "b"])
        XCTAssertTrue(list.drop(.tab("a"), on: .tab("b"), zone: .after))
        XCTAssertEqual(list.today.map(\.id), ["p0", "b", "a"])
        XCTAssertTrue(list.drop(.tab("a"), on: .tab("p0"), zone: .before))
        XCTAssertEqual(list.today.map(\.id), ["a", "p0", "b"])
        XCTAssertEqual(list.today.map(\.position), [0, 1, 2])
    }

    func testFoldersStayInPinned() {
        var list = sample()
        XCTAssertFalse(list.drop(.folder("G"), on: .tab("a"), zone: .after))
        XCTAssertFalse(list.drop(.folder("G"), on: .tab("x"), zone: .before))
        XCTAssertEqual(describe(list.pinnedTree), "p0 [F: f0] [G: g0] [H:] p1")
    }

    func testDroppingOnItselfChangesNothing() {
        var list = sample()
        XCTAssertFalse(list.drop(.tab("g0"), on: .tab("g0"), zone: .after))
        XCTAssertEqual(describe(list.pinnedTree), "p0 [F: f0] [G: g0] [H:] p1")
    }

    // MARK: Zones

    func testRowZones() {
        XCTAssertEqual(TabList.dropZone(atY: 3, height: 32), .before)
        XCTAssertEqual(TabList.dropZone(atY: 15, height: 32), .before)
        XCTAssertEqual(TabList.dropZone(atY: 17, height: 32), .after)
        XCTAssertEqual(TabList.dropZone(atY: 31, height: 32), .after)
    }

    func testFolderZones() {
        XCTAssertEqual(TabList.dropZone(atY: 4, height: 32, folder: .closedOrEmpty), .before)
        XCTAssertEqual(TabList.dropZone(atY: 9, height: 32, folder: .closedOrEmpty), .into)
        XCTAssertEqual(TabList.dropZone(atY: 23, height: 32, folder: .closedOrEmpty), .into)
        XCTAssertEqual(TabList.dropZone(atY: 28, height: 32, folder: .closedOrEmpty), .after)
        // Below an open folder's row come its contents: the bottom edge means its start.
        XCTAssertEqual(TabList.dropZone(atY: 28, height: 32, folder: .openWithContents), .intoStart)
        // A dragged folder goes before or after another, never in.
        XCTAssertEqual(TabList.dropZone(atY: 12, height: 32, folder: .closedOrEmpty, draggingFolder: true), .before)
        XCTAssertEqual(TabList.dropZone(atY: 20, height: 32, folder: .closedOrEmpty, draggingFolder: true), .after)
    }
}
