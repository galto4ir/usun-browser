import Foundation
@testable import UsunCore

/// Made-up browser data for the import tests. Nothing here is read from a real browser.
enum ImportFixtures {
    /// A new empty folder in the temporary directory. The caller removes it.
    static func makeTemporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("usun-import-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: Arc

    /// When the fixture's one Today tab was last active (seconds since 2001).
    static let arcTodayTabLastActive: Double = 800_000_000

    /// Arc's `StorableSidebar.json`, version 1 (`sidebarSyncState`, models in `value`).
    static let arcSidebar: Data = makeArcSidebar(legacy: false)
    /// The same sidebar in the older layout: `sidebar.containers`, models not wrapped.
    static let arcSidebarLegacy: Data = makeArcSidebar(legacy: true)

    private static func makeArcSidebar(legacy: Bool) -> Data {
        /// An id followed by its model, as Arc alternates them.
        func entry(_ id: String, _ model: [String: Any]) -> [Any] {
            var model = model
            model["id"] = id
            let wrapped: [String: Any] = legacy ? model : ["value": model]
            return [id, wrapped]
        }
        func item(_ id: String, children: [String] = [], title: String? = nil, data: [String: Any]) -> [Any] {
            let name: Any = title ?? NSNull()
            return entry(id, ["childrenIds": children, "title": name, "data": data])
        }
        func tab(_ id: String, _ url: String, _ pageTitle: String, title: String? = nil, lastActive: Double? = nil) -> [Any] {
            var saved: [String: Any] = ["savedURL": url, "savedTitle": pageTitle]
            if let lastActive { saved["timeLastActiveAt"] = lastActive }
            return item(id, title: title, data: ["tab": saved])
        }
        func container(_ id: String, children: [String] = [], type: [String: Any]) -> [Any] {
            item(id, children: children, data: ["itemContainer": ["containerType": type]])
        }
        let profile1: [String: Any] = ["custom": ["_0": ["directoryBasename": "Profile 1"]]]

        let spaces: [Any] =
            entry("space-B", [
                "title": "Home",
                "profile": ["default": true],
                "customInfo": ["iconType": ["icon": "star"]],
                "containerIDs": ["pinned", "B-pinned", "unpinned", "B-unpinned"],
            ])
            + entry("space-A", [
                "title": "Work",
                "profile": profile1,
                "customInfo": [
                    "iconType": ["emoji_v2": "💼"],
                    "windowTheme": ["primaryColorPalette": ["midTone": ["red": 0, "green": 0.76, "blue": 1, "alpha": 1]]],
                ],
                "containerIDs": ["unpinned", "A-unpinned", "pinned", "A-pinned"],
            ])

        var items: [Any] = []
        items += container("A-pinned", children: ["tab-mail", "folder-1", "no-such-item", "tab-settings", "folder-loop"],
                           type: ["spaceItems": ["_0": "space-A"]])
        items += tab("tab-mail", "https://mail.example.com/", "Mail")
        items += item("folder-1", children: ["tab-docs", "tab-calendar"], title: "Folder", data: ["list": [String: Any]()])
        items += tab("tab-docs", "https://docs.example.com/", "Docs", title: "My Docs")
        items += tab("tab-calendar", "https://calendar.example.com/", "Calendar")
        items += tab("tab-settings", "chrome://settings", "Settings")
        items += item("folder-loop", children: ["folder-loop"], title: "Loop", data: ["list": [String: Any]()])
        items += container("A-unpinned", children: ["tab-news"], type: ["spaceItems": ["_0": "space-A"]])
        items += tab("tab-news", "https://news.example.com/", "News", lastActive: arcTodayTabLastActive)
        items += container("B-pinned", type: ["spaceItems": ["_0": "space-B"]])
        items += container("B-unpinned", type: ["spaceItems": ["_0": "space-B"]])
        items += container("top-apps-1", children: ["tab-favorite"], type: ["topApps": ["_0": profile1]])
        items += tab("tab-favorite", "https://usun.dev/", "Usun")

        let root: [String: Any]
        if legacy {
            root = ["version": 1, "sidebar": ["containers": [["global": [String: Any]()], ["spaces": spaces, "items": items]]]]
        } else {
            root = ["version": 1, "sidebarSyncState": [
                "container": ["value": ["orderedSpaceIDs": ["space-B", "space-A"]]],
                "spaceModels": spaces,
                "items": items,
            ]]
        }
        // The fixture is fixed: it always serializes.
        return try! JSONSerialization.data(withJSONObject: root)
    }
}
