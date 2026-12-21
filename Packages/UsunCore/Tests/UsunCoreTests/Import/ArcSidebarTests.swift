import XCTest
@testable import UsunCore

final class ArcSidebarTests: XCTestCase {
    private func assertFixture(_ result: ArcSidebar.Result, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(result.favorites, ["Profile 1": [
            ImportedTab(url: "https://usun.dev/", title: "Usun", isPinned: true, arcID: "tab-favorite"),
        ]], file: file, line: line)
        let spaces = result.spaces
        XCTAssertEqual(spaces.map(\.title), ["Home", "Work"], "the order is orderedSpaceIDs'", file: file, line: line)
        guard spaces.count == 2 else { return }

        let home = spaces[0]
        XCTAssertEqual(home.id, "space-B", file: file, line: line)
        XCTAssertNil(home.icon, "a named icon is not an emoji", file: file, line: line)
        XCTAssertEqual(home.iconName, "star", file: file, line: line)
        XCTAssertNil(home.color, file: file, line: line)
        XCTAssertNil(home.theme, "no windowTheme, no theme", file: file, line: line)
        XCTAssertEqual(home.profileDirectory, "Default", file: file, line: line)
        XCTAssertEqual(home.pinned, [], file: file, line: line)
        XCTAssertEqual(home.today, [], file: file, line: line)
        XCTAssertEqual(home.tabs, [], file: file, line: line)

        let work = spaces[1]
        XCTAssertEqual(work.id, "space-A", file: file, line: line)
        XCTAssertEqual(work.icon, "💼", file: file, line: line)
        XCTAssertNil(work.iconName, file: file, line: line)
        XCTAssertEqual(work.color, "#00c2ff", "the background colour wins over the palette's", file: file, line: line)
        XCTAssertEqual(work.theme, ProfileTheme(appearance: .light, intensity: 0.7, grain: 0.2, glass: 1), file: file, line: line)
        XCTAssertEqual(work.profileDirectory, "Profile 1", file: file, line: line)
        let mail = ImportedTab(url: "https://mail.example.com/", title: "Mail", isPinned: true, arcID: "tab-mail")
        let docs = ImportedTab(
            url: "https://docs.example.com/", title: "Docs", customTitle: "My Docs", isPinned: true, arcID: "tab-docs"
        )
        let wiki = ImportedTab(url: "https://wiki.example.com/", title: "Wiki", isPinned: true, arcID: "tab-wiki")
        let calendar = ImportedTab(url: "https://calendar.example.com/", title: "Calendar", isPinned: true, arcID: "tab-calendar")
        let news = ImportedTab(
            url: "https://news.example.com/", title: "News", isPinned: false,
            lastActive: Date(timeIntervalSinceReferenceDate: ImportFixtures.arcTodayTabLastActive), arcID: "tab-news"
        )
        // Unknown ids and chrome:// tabs are skipped; a folder inside itself (or inside its
        // own subfolder) is not walked again.
        XCTAssertEqual(work.pinned, [
            .tab(mail),
            .folder(title: "Folder", children: [.tab(docs), .folder(title: "Inner", children: [.tab(wiki)]), .tab(calendar)]),
            .folder(title: "Loop", children: []),
        ], file: file, line: line)
        XCTAssertEqual(work.today, [news], file: file, line: line)
        XCTAssertEqual(work.tabs, [mail, docs, wiki, calendar, news], file: file, line: line)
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
        XCTAssertEqual(spaces[0].tabs, [ImportedTab(url: "file:///tmp/b.html", title: "", isPinned: true, arcID: "t2")])
        XCTAssertEqual(spaces[1].tabs, [])
        XCTAssertEqual(result.favorites, [
            "Default": [ImportedTab(url: "https://a.example/", title: "A", isPinned: true, arcID: "fav")],
        ])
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

    /// A sidebar with one space on the default profile whose `customInfo` is `custom`
    /// (JSON), and the given pinned/unpinned items.
    private func space(customInfo custom: String, items: String = "") throws -> ArcSidebar.Space {
        let json = """
        {"sidebarSyncState": {
          "spaceModels": ["s", {"value": {"id": "s", "title": "S", "customInfo": \(custom),
                                          "containerIDs": ["pinned", "p", "unpinned", "u"]}}],
          "items": [\(items)]
        }}
        """
        return try XCTUnwrap(try ArcSidebar.read(from: Data(json.utf8)).spaces.first)
    }

    private func theme(_ single: String) -> String {
        "{\"windowTheme\": {\"background\": {\"single\": {\"_0\": \(single)}}}}"
    }

    func testThemeDefaultsAndClamping() throws {
        // No appearance or modifiers: the new-profile defaults.
        let bare = try space(customInfo: theme("""
            {"style": {"color": {"_0": {"blendedSingleColor": {"_0": {"color": {"red": 0.4, "green": 0.4, "blue": 0.537}}}}}}}
            """))
        XCTAssertEqual(bare.color, "#666689")
        XCTAssertEqual(bare.theme, ProfileTheme.newProfile)

        // Out of range and unknown values.
        let odd = try space(customInfo: theme("""
            {"contentOverBackgroundAppearance": "sepia",
             "style": {"color": {"_0": {"blendedSingleColor": {"_0": {
               "color": {"red": 1, "green": 1},
               "modifiers": {"intensityFactor": 3, "noiseFactor": -1}}}}}}}
            """))
        XCTAssertNil(odd.color, "a colour needs all three parts")
        XCTAssertEqual(odd.theme, ProfileTheme(appearance: .dark, intensity: 1, grain: 0, glass: 1))

        let dark = try space(customInfo: theme("""
            {"contentOverBackgroundAppearance": "dark",
             "style": {"color": {"_0": {"blendedSingleColor": {"_0": {
               "color": {"red": 0.4, "green": 0.4, "blue": 0.537},
               "modifiers": {"intensityFactor": 0.6, "noiseFactor": 0.4, "overlay": "grain"}}}}}}}
            """))
        XCTAssertEqual(dark.theme, ProfileTheme(appearance: .dark, intensity: 0.6, grain: 0.4, glass: 1))

        // No windowTheme, or one without a single background: no theme.
        XCTAssertNil(try space(customInfo: "{}").theme)
        XCTAssertNil(try space(customInfo: "{\"windowTheme\": {\"background\": {\"gradient\": {}}}}").theme)
        // The older palette still gives the colour.
        let legacy = try space(customInfo: """
            {"windowTheme": {"primaryColorPalette": {"midTone": {"red": 0, "green": 0.76, "blue": 1}}}}
            """)
        XCTAssertEqual(legacy.color, "#00c2ff")
        XCTAssertNil(legacy.theme)
    }

    func testIconKinds() throws {
        let emoji = try space(customInfo: "{\"iconType\": {\"emoji_v2\": \"🧪\", \"emoji\": 129514}}")
        XCTAssertEqual(emoji.icon, "🧪")
        XCTAssertNil(emoji.iconName)
        let named = try space(customInfo: "{\"iconType\": {\"icon\": \"planet\"}}")
        XCTAssertNil(named.icon)
        XCTAssertEqual(named.iconName, "planet")
        let empty = try space(customInfo: "{\"iconType\": {\"emoji_v2\": \"\", \"icon\": \"\"}}")
        XCTAssertNil(empty.icon)
        XCTAssertNil(empty.iconName)
        let none = try space(customInfo: "{}")
        XCTAssertNil(none.icon)
        XCTAssertNil(none.iconName)
    }

    func testTreeKeepsNestingAndSkipsUnknownAndRepeatedItems() throws {
        func tab(_ id: String) -> String {
            "\"\(id)\", {\"value\": {\"id\": \"\(id)\", \"childrenIds\": [], \"data\": {\"tab\": {\"savedURL\": \"https://\(id).example/\"}}}}"
        }
        func list(_ id: String, _ title: String?, _ children: [String]) -> String {
            let name = title.map { "\"\($0)\"" } ?? "null"
            let ids = children.map { "\"\($0)\"" }.joined(separator: ", ")
            return "\"\(id)\", {\"value\": {\"id\": \"\(id)\", \"title\": \(name), \"childrenIds\": [\(ids)], \"data\": {\"list\": {}}}}"
        }
        func container(_ id: String, _ children: [String]) -> String {
            let ids = children.map { "\"\($0)\"" }.joined(separator: ", ")
            return "\"\(id)\", {\"value\": {\"id\": \"\(id)\", \"childrenIds\": [\(ids)], \"data\": {\"itemContainer\": {}}}}"
        }
        let items = [
            container("p", ["a", "f1", "ghost", "a"]),
            tab("a"),
            list("f1", "One", ["f2", "b"]),
            list("f2", nil, ["f3", "c"]),
            list("f3", "Three", ["f1", "d"]),
            tab("b"), tab("c"), tab("d"),
            // A folder in Today is flattened, and a tab already in Pinned is not repeated.
            container("u", ["f4", "b"]),
            list("f4", "Four", ["e"]),
            tab("e"),
        ].joined(separator: ", ")
        let result = try space(customInfo: "{}", items: items)
        func t(_ id: String, pinned: Bool = true) -> ImportedTab {
            ImportedTab(url: "https://\(id).example/", isPinned: pinned, arcID: id)
        }
        XCTAssertEqual(result.pinned, [
            .tab(t("a")),
            .folder(title: "One", children: [
                .folder(title: "", children: [.folder(title: "Three", children: [.tab(t("d"))]), .tab(t("c"))]),
                .tab(t("b")),
            ]),
        ])
        XCTAssertEqual(result.today, [t("e", pinned: false)])
    }

    func testIconCacheNameIsTheMD5OfTheLowercasedID() {
        XCTAssertEqual(ArcSidebar.iconCacheName(forItemID: "ABC"), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(ArcSidebar.iconCacheName(forItemID: "abc"), "900150983cd24fb0d6963f7d28e17f72")
    }

    func testColorsAreClampedAndNeedAllThreeParts() {
        XCTAssertEqual(ArcSidebar.hex(from: ["red": 1.4, "green": -0.2, "blue": 0.5]), "#ff0080")
        XCTAssertNil(ArcSidebar.hex(from: ["red": 1, "green": 1]))
        XCTAssertNil(ArcSidebar.hex(from: "blue"))
    }
}
