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
}
