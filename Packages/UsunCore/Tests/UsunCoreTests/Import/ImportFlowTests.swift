import XCTest
@testable import UsunCore

final class ImportFlowTests: XCTestCase {
    private func item(_ id: String, _ source: ImportSource, space: Bool = false) -> ImportChoiceSummary {
        ImportChoiceSummary(id: id, source: source, title: id, detail: "", icon: nil, isSpace: space)
    }

    func testTilesGroupItemsByBrowserInImportSourceOrder() {
        let items = [
            item("chrome:Default", .chrome), item("arc:a", .arc, space: true),
            item("chrome:Profile 1", .chrome), item("arc:b", .arc, space: true), item("arc:c", .arc, space: true),
        ]
        let tiles = ImportFlow.tiles(from: items)
        XCTAssertEqual(tiles.map(\.source), [.arc, .chrome])
        XCTAssertEqual(tiles[0].itemIDs, ["arc:a", "arc:b", "arc:c"], "items keep their order")
        XCTAssertEqual(tiles[0].detail, "3 Spaces")
        XCTAssertEqual(tiles[1].detail, "2 profiles")
        XCTAssertEqual(tiles[1].title, "Chrome")
    }

    func testTileDetailIsSingularForOne() {
        XCTAssertEqual(ImportFlow.tiles(from: [item("arc:a", .arc, space: true)])[0].detail, "1 Space")
        XCTAssertEqual(ImportFlow.tiles(from: [item("edge:Default", .edge)])[0].detail, "1 profile")
    }

    func testNoItemsMeansNoTiles() {
        XCTAssertEqual(ImportFlow.tiles(from: []), [])
    }

    private var twoTiles: [ImportTile] {
        ImportFlow.tiles(from: [
            item("arc:a", .arc, space: true), item("arc:b", .arc, space: true), item("chrome:Default", .chrome),
        ])
    }

    func testEverythingStartsChosen() {
        let selection = ImportSelection(tiles: twoTiles)
        XCTAssertEqual(selection.count, 3)
        XCTAssertTrue(selection.isChosen(tile: twoTiles[0]))
        XCTAssertTrue(selection.isChosen(item: "chrome:Default"))
    }

    func testTogglingATileSetsAllItsItems() {
        var selection = ImportSelection(tiles: twoTiles)
        selection.toggle(tile: twoTiles[0])
        XCTAssertFalse(selection.isChosen(tile: twoTiles[0]))
        XCTAssertEqual(selection.chosen, ["chrome:Default"])
        selection.toggle(tile: twoTiles[0])
        XCTAssertEqual(selection.count, 3)
    }

    func testATileIsChosenWhileAnyOfItsItemsIs() {
        var selection = ImportSelection(tiles: twoTiles)
        selection.set(item: "arc:a", on: false)
        XCTAssertTrue(selection.isChosen(tile: twoTiles[0]), "arc:b is still on")
        selection.set(item: "arc:b", on: false)
        XCTAssertFalse(selection.isChosen(tile: twoTiles[0]))
        // A partly-on tile counts as chosen, so clicking it turns all its items off.
        selection.set(item: "arc:a", on: true)
        selection.toggle(tile: twoTiles[0])
        XCTAssertFalse(selection.isChosen(tile: twoTiles[0]), "a chosen tile toggles off")
        // An unchosen tile turns all its items on.
        selection.toggle(tile: twoTiles[0])
        XCTAssertTrue(selection.isChosen(item: "arc:a") && selection.isChosen(item: "arc:b"))
    }

    func testChosenIDsKeepTheFoundOrder() {
        var selection = ImportSelection(tiles: twoTiles)
        selection.set(item: "arc:a", on: false)
        XCTAssertEqual(selection.orderedChosen, ["arc:b", "chrome:Default"])
        selection.set(item: "nope", on: true)
        XCTAssertEqual(selection.count, 2, "an id that belongs to no tile is ignored")
    }

    func testImportButtonTitle() {
        XCTAssertEqual(ImportFlow.importButtonTitle(count: 1), "Import 1 Profile")
        XCTAssertEqual(ImportFlow.importButtonTitle(count: 5), "Import 5 Profiles")
        XCTAssertEqual(ImportFlow.importButtonTitle(count: 0), "Import")
    }

    func testStagesMoveTheBarForwardAndSayWhatIsHappening() {
        let stages: [ImportStage] = [.waiting, .readingBookmarks, .readingHistory, .readingCookies, .saving, .writingCookies, .done]
        let progress = stages.map(\.progress)
        XCTAssertEqual(progress, progress.sorted(), "never goes back")
        XCTAssertEqual(ImportStage.waiting.progress, 0)
        XCTAssertEqual(ImportStage.done.progress, 1)
        XCTAssertEqual(ImportStage.failed.progress, 1)
        XCTAssertEqual(ImportStage.readingCookies.status, "Reading logins…")
        XCTAssertEqual(ImportStage.writingCookies.status, "Bringing logins…")
        XCTAssertEqual(ImportStage.waiting.status, "Waiting")
        XCTAssertTrue(ImportStage.saving.isRunning)
        XCTAssertFalse(ImportStage.waiting.isRunning)
        XCTAssertFalse(ImportStage.done.isRunning)
    }

    func testCountsLineOfOneProfileLeavesOutZeros() {
        let profile = ImportSummary.Profile(profileID: "p", name: "Work", tabs: 18, bookmarks: 412, history: 0,
                                            cookiesFound: 30, cookiesImported: 29)
        XCTAssertEqual(ImportFlow.countsLine(profile), "18 tabs · 412 bookmarks · 29 cookies")
        XCTAssertEqual(ImportFlow.countsLine(ImportSummary.Profile(profileID: "p", name: "E")), "Nothing to bring over")
        XCTAssertEqual(ImportFlow.countsLine(ImportSummary.Profile(profileID: "p", name: "E", tabs: 1, history: 1)),
                       "1 tab · 1 history entry")
    }

    func testTotalsAddUpCreatedProfiles() {
        let summary = ImportSummary(profiles: [
            .init(profileID: "a", name: "A", tabs: 2, bookmarks: 3, history: 4, savedPasswords: 1),
            .init(profileID: "b", name: "B", tabs: 1, savedPasswords: 2),
            .init(profileID: "", name: "C", tabs: 9, savedPasswords: 4, problems: ["failed"]),
        ])
        let totals = ImportTotals(summary: summary)
        XCTAssertEqual(totals.profiles, 2, "a Profile that could not be created doesn't count")
        XCTAssertEqual(totals.tabs, 3)
        XCTAssertEqual(totals.savedPasswords, 7, "saved passwords count over every item read")
        XCTAssertEqual(totals.line, "3 tabs · 3 bookmarks · 4 history entries")
        XCTAssertEqual(ImportTotals(summary: ImportSummary()).line, "")
    }
}
