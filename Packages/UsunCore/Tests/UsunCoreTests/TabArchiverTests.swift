import XCTest
@testable import UsunCore

final class TabArchiverTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func tab(_ id: String, _ section: TabSection, idleHours: Double, position: Int) -> TabRecord {
        let lastActive = now.addingTimeInterval(-idleHours * 3600)
        return TabRecord(id: id, profileID: "personal", section: section, position: position,
                         url: "https://example.com/\(id)", lastActive: lastActive, created: lastActive)
    }

    func testArchivesTodayTabsIdleForTwelveHours() {
        let list = TabList([
            tab("old", .today, idleHours: 13, position: 0),
            tab("edge", .today, idleHours: 12, position: 1),
            tab("fresh", .today, idleHours: 11.9, position: 2),
        ])
        XCTAssertEqual(TabArchiver.idsToArchive(in: list, selectedID: nil, now: now), ["old", "edge"])
    }

    func testNeverArchivesPinnedTabs() {
        let list = TabList([tab("pin", .pinned, idleHours: 500, position: 0)])
        XCTAssertEqual(TabArchiver.idsToArchive(in: list, selectedID: nil, now: now), [])
    }

    func testNeverArchivesTheSelectedTab() {
        let list = TabList([tab("old", .today, idleHours: 50, position: 0)])
        XCTAssertEqual(TabArchiver.idsToArchive(in: list, selectedID: "old", now: now), [])
    }

    func testIntervalCanBeChanged() {
        let list = TabList([tab("a", .today, idleHours: 2, position: 0)])
        XCTAssertEqual(TabArchiver.idsToArchive(in: list, selectedID: nil, now: now, interval: 3600), ["a"])
    }

    func testNeverArchivesFavoritesOrPinnedTabsInFolders() {
        let lastActive = now.addingTimeInterval(-500 * 3600)
        let list = TabList([
            TabRecord(id: "fav", profileID: "personal", section: .favorite, position: 0,
                      url: "https://example.com/fav", lastActive: lastActive, created: lastActive),
            TabRecord(id: "deep", profileID: "personal", section: .pinned, position: 0, folderID: "G",
                      url: "https://example.com/deep", lastActive: lastActive, created: lastActive),
            tab("old", .today, idleHours: 500, position: 0),
        ], folders: [
            FolderRecord(id: "F", profileID: "personal", title: "F"),
            FolderRecord(id: "G", profileID: "personal", parentID: "F", title: "G"),
        ])
        XCTAssertEqual(list.tab(id: "deep")?.folderID, "G")
        XCTAssertEqual(TabArchiver.idsToArchive(in: list, selectedID: nil, now: now), ["old"])
    }

    func testASplitArchivesOnlyWhenAllItsTabsAreIdleAndNoneIsSelected() {
        let now = Date(timeIntervalSinceReferenceDate: 900_000_000)
        let old = now.addingTimeInterval(-13 * 3600)
        let recent = now.addingTimeInterval(-3600)
        func tab(_ id: String, _ position: Int, _ date: Date) -> TabRecord {
            TabRecord(id: id, profileID: "personal", section: .today, position: position,
                      url: "https://example.com/\(id)", lastActive: date, created: date)
        }
        var list = TabList([tab("a", 0, old), tab("b", 1, old), tab("c", 2, recent), tab("d", 3, old)])
        list.insert("b", beside: "a", edge: .right)
        list.insert("d", beside: "c", edge: .right)
        XCTAssertEqual(Set(TabArchiver.idsToArchive(in: list, selectedID: nil, now: now)), ["a", "b"],
                       "c is recent, so its split stays")
        XCTAssertEqual(TabArchiver.idsToArchive(in: list, selectedID: "b", now: now), [], "a selected pane keeps its split")
    }
}
