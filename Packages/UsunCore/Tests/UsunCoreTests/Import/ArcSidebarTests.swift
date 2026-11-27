import XCTest
@testable import UsunCore

final class ArcSidebarTests: XCTestCase {
    private func assertFixture(_ result: ArcSidebar.Result, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(result.favorites, ["Profile 1": [ImportedTab(url: "https://usun.dev/", title: "Usun", isPinned: true)]],
                       file: file, line: line)
        let spaces = result.spaces
        XCTAssertEqual(spaces.map(\.title), ["Home", "Work"], "the order is orderedSpaceIDs'", file: file, line: line)
        guard spaces.count == 2 else { return }

        let home = spaces[0]
        XCTAssertEqual(home.id, "space-B", file: file, line: line)
        XCTAssertNil(home.icon, "a named icon is not an emoji", file: file, line: line)
        XCTAssertNil(home.color, file: file, line: line)
        XCTAssertEqual(home.profileDirectory, "Default", file: file, line: line)
        XCTAssertEqual(home.tabs, [], file: file, line: line)

        let work = spaces[1]
        XCTAssertEqual(work.id, "space-A", file: file, line: line)
        XCTAssertEqual(work.icon, "💼", file: file, line: line)
        XCTAssertEqual(work.color, "#00c2ff", file: file, line: line)
        XCTAssertEqual(work.profileDirectory, "Profile 1", file: file, line: line)
        XCTAssertEqual(work.tabs, [
            ImportedTab(url: "https://mail.example.com/", title: "Mail", isPinned: true),
            ImportedTab(url: "https://docs.example.com/", title: "Docs", customTitle: "My Docs", isPinned: true),
            ImportedTab(url: "https://calendar.example.com/", title: "Calendar", isPinned: true),
            ImportedTab(
                url: "https://news.example.com/", title: "News", isPinned: false,
                lastActive: Date(timeIntervalSinceReferenceDate: ImportFixtures.arcTodayTabLastActive)
            ),
        ], file: file, line: line)
    }

    func testSpacesWithTheirTabsInOrder() throws {
        assertFixture(try ArcSidebar.read(from: ImportFixtures.arcSidebar))
    }

    func testTheLegacyLayoutParsesTheSame() throws {
        assertFixture(try ArcSidebar.read(from: ImportFixtures.arcSidebarLegacy))
    }

    func testMalformedJSONIsUnreadable() {
        for text in ["{ not json", "[1, 2]", "{\"version\": 1}", ""] {
            XCTAssertThrowsError(try ArcSidebar.read(from: Data(text.utf8)), text) { error in
                XCTAssertEqual(error as? ArcSidebar.Error, .unreadable)
            }
        }
    }

    func testFavoritesArePerProfileFolder() throws {
        // Two spaces on the default profile, one favorite: it is the folder's, not a space's.
        let json = """
        {"sidebarSyncState": {
          "container": {"value": {"orderedSpaceIDs": ["s2", "s1"]}},
          "spaceModels": [
            "s1", {"value": {"id": "s1", "title": "One", "profile": {"default": true}, "containerIDs": []}},
            "s2", {"value": {"id": "s2", "title": "Two", "containerIDs": ["pinned", "p2"]}}
          ],
          "items": [
            "top", {"value": {"id": "top", "childrenIds": ["fav"], "data": {"itemContainer": {"containerType": {"topApps": {"_0": {"default": true}}}}}}},
            "fav", {"value": {"id": "fav", "childrenIds": [], "title": null, "data": {"tab": {"savedURL": "https://a.example/", "savedTitle": "A"}}}},
            "p2", {"value": {"id": "p2", "childrenIds": ["t2"], "data": {"itemContainer": {"containerType": {"spaceItems": {"_0": "s2"}}}}}},
            "t2", {"value": {"id": "t2", "childrenIds": [], "data": {"tab": {"savedURL": "file:///tmp/b.html"}}}}
          ]
        }}
        """
        let result = try ArcSidebar.read(from: Data(json.utf8))
        let spaces = result.spaces
        XCTAssertEqual(spaces.map(\.title), ["Two", "One"])
        XCTAssertEqual(spaces[0].profileDirectory, "Default", "a space without a profile uses the default one")
        XCTAssertEqual(spaces[0].tabs, [ImportedTab(url: "file:///tmp/b.html", title: "", isPinned: true)])
        XCTAssertEqual(spaces[1].tabs, [])
        XCTAssertEqual(result.favorites, ["Default": [ImportedTab(url: "https://a.example/", title: "A", isPinned: true)]])
    }

    func testSpacesWithABadProfileFolderAreSkipped() throws {
        func space(_ id: String, _ folder: String) -> String {
            let profile = "{\"custom\": {\"_0\": {\"directoryBasename\": \"\(folder)\"}}}"
            return "\"\(id)\", {\"value\": {\"id\": \"\(id)\", \"title\": \"\(id)\", \"profile\": \(profile)}}"
        }
        let bad = ["", ".", "..", "../Chrome", "/tmp", "a:b"]
        let models = bad.enumerated().map { space("bad\($0.offset)", $0.element) } + [space("good", "Profile 2")]
        let json = """
        {"sidebarSyncState": {
          "spaceModels": [\(models.joined(separator: ", "))],
          "items": [
            "top", {"value": {"id": "top", "childrenIds": ["fav"], "data": {"itemContainer": {"containerType": {"topApps": {"_0": {"custom": {"_0": {"directoryBasename": ".."}}}}}}}}},
            "fav", {"value": {"id": "fav", "childrenIds": [], "data": {"tab": {"savedURL": "https://a.example/"}}}}
          ]
        }}
        """
        let result = try ArcSidebar.read(from: Data(json.utf8))
        XCTAssertEqual(result.spaces.map(\.id), ["good"])
        XCTAssertEqual(result.spaces.first?.profileDirectory, "Profile 2")
        XCTAssertEqual(result.favorites, [:], "favorites of a bad folder are skipped too")
    }

    func testColorsAreClampedAndNeedAllThreeParts() {
        XCTAssertEqual(ArcSidebar.hex(from: ["red": 1.4, "green": -0.2, "blue": 0.5]), "#ff0080")
        XCTAssertNil(ArcSidebar.hex(from: ["red": 1, "green": 1]))
        XCTAssertNil(ArcSidebar.hex(from: "blue"))
    }
}
