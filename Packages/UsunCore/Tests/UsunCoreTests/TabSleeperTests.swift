import XCTest
@testable import UsunCore

final class TabSleeperTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func tab(_ id: String, _ section: TabSection, idleMinutes: Double, position: Int) -> TabRecord {
        let lastActive = now.addingTimeInterval(-idleMinutes * 60)
        return TabRecord(id: id, profileID: "personal", section: section, position: position,
                         url: "https://example.com/\(id)", lastActive: lastActive, created: lastActive)
    }

    private func sleep(_ list: TabList, selected: String? = nil, loaded: Set<String>? = nil,
                       keepAwake: Set<String> = [], interval: TimeInterval = 30 * 60) -> [String] {
        TabSleeper.idsToSleep(in: list, selectedID: selected, loaded: loaded ?? Set(list.all.map(\.id)),
                              keepAwake: keepAwake, now: now, interval: interval)
    }

    func testSleepsLoadedTabsIdleForTheInterval() {
        let list = TabList([
            tab("old", .today, idleMinutes: 45, position: 0),
            tab("edge", .today, idleMinutes: 30, position: 1),
            tab("fresh", .today, idleMinutes: 29, position: 2),
        ])
        XCTAssertEqual(sleep(list), ["old", "edge"])
        XCTAssertEqual(sleep(list, interval: 15 * 60), ["old", "edge", "fresh"])
    }

    func testDefaultIsFifteenMinutes() {
        XCTAssertEqual(TabSleeper.defaultInterval, 15 * 60)
        XCTAssertEqual(TabSleeper.interval(fromSetting: nil), 15 * 60)
        XCTAssertNil(TabSleeper.interval(fromSetting: "never"))
        XCTAssertEqual(TabSleeper.interval(fromSetting: "3600"), 3600)
        XCTAssertEqual(TabSleeper.interval(fromSetting: "junk"), 15 * 60)
        XCTAssertEqual(TabSleeper.setting(for: nil), "never")
        XCTAssertEqual(TabSleeper.setting(for: 900), "900")
        XCTAssertEqual(TabSleeper.intervalChoices.map(TabSleeper.title(of:)),
                       ["5 minutes", "15 minutes", "30 minutes", "1 hour", "2 hours", "Never"])
    }

    func testOnlyLoadedTabsAreCandidates() {
        let list = TabList([tab("a", .today, idleMinutes: 90, position: 0), tab("b", .today, idleMinutes: 90, position: 1)])
        XCTAssertEqual(sleep(list, loaded: ["b"]), ["b"])
    }

    func testPinnedTabsAndFavoritesSleepTooButTheSelectedTabStaysAwake() {
        let list = TabList([
            tab("pin", .pinned, idleMinutes: 900, position: 0),
            tab("fav", .favorite, idleMinutes: 900, position: 0),
            tab("shown", .today, idleMinutes: 900, position: 0),
            tab("recentPin", .pinned, idleMinutes: 1, position: 1),
        ])
        XCTAssertEqual(Set(sleep(list, selected: "shown")), ["pin", "fav"])
    }

    func testAHiddenProfilesSelectedTabSleepsWhenNoSelectionIsPassed() {
        let list = TabList([tab("shown", .today, idleMinutes: 900, position: 0)])
        XCTAssertEqual(sleep(list, selected: nil), ["shown"])
    }

    func testKeepAwakeIsRespected() {
        let list = TabList([tab("music", .today, idleMinutes: 90, position: 0), tab("doc", .today, idleMinutes: 90, position: 1)])
        XCTAssertEqual(sleep(list, keepAwake: ["music"]), ["doc"])
    }

    func testASplitSleepsOnlyWhenAllItsTabsAreIdleAndNoneIsSelected() {
        var list = TabList([
            tab("a", .today, idleMinutes: 60, position: 0), tab("b", .today, idleMinutes: 60, position: 1),
            tab("c", .today, idleMinutes: 60, position: 2), tab("d", .today, idleMinutes: 5, position: 3),
        ])
        list.insert("b", beside: "a", edge: .right)
        list.insert("d", beside: "c", edge: .right)
        XCTAssertEqual(Set(sleep(list)), ["a", "b"], "d is recent, so its split stays awake")
        XCTAssertEqual(sleep(list, selected: "b"), [], "a selected pane keeps its split awake")
        XCTAssertEqual(sleep(list, keepAwake: ["a"]), [], "a pane kept awake keeps its split awake")
    }
}
