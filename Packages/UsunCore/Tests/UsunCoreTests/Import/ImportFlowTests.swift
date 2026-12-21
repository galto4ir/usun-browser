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
    }

    func testImportButtonTitle() {
        XCTAssertEqual(ImportFlow.importButtonTitle(count: 1), "Import 1 Profile")
        XCTAssertEqual(ImportFlow.importButtonTitle(count: 5), "Import 5 Profiles")
        XCTAssertEqual(ImportFlow.importButtonTitle(count: 0), "Import")
    }
}
