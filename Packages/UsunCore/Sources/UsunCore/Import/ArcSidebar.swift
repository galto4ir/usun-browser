import CryptoKit
import Foundation

/// Reads Arc's `StorableSidebar.json` (format version 1): its Spaces, each with its
/// Pinned tree (tabs and nested folders), today tabs, theme and icon, and each Arc
/// profile's favorites.
public enum ArcSidebar {
    public enum Error: Swift.Error, Equatable {
        /// The data isn't JSON, or isn't a sidebar file this version understands.
        case unreadable
    }

    public struct Space: Equatable, Sendable {
        public var id: String
        public var title: String
        /// The Space's emoji, or nil if it uses one of Arc's named icons.
        public var icon: String?
        /// The name of Arc's icon (`{"icon": "planet"}`), or nil if it has an emoji or none.
        /// `ProfileIcon.fromArc(_:exists:)` turns it into a symbol.
        public var iconName: String?
        /// "#rrggbb" from the Space's theme, or nil if it has none.
        public var color: String?
        /// The theme (`windowTheme.background.single`), or nil if the Space has none.
        public var theme: ProfileTheme?
        /// The Arc profile folder the Space browses with ("Default", "Profile 1"…).
        public var profileDirectory: String
        /// Pinned: tabs and folders (Arc's lists), nested, in order.
        public var pinned: [ImportedNode]
        /// Today's tabs (folders there are flattened). Favorites are in `Result.favorites`.
        public var today: [ImportedTab]

        public init(
            id: String, title: String, icon: String? = nil, iconName: String? = nil, color: String? = nil,
            theme: ProfileTheme? = nil, profileDirectory: String, pinned: [ImportedNode] = [], today: [ImportedTab] = []
        ) {
            self.id = id
            self.title = title
            self.icon = icon
            self.iconName = iconName
            self.color = color
            self.theme = theme
            self.profileDirectory = profileDirectory
            self.pinned = pinned
            self.today = today
        }

        /// Pinned tabs depth-first, then today's tabs.
        public var tabs: [ImportedTab] { ImportedNode.tabs(in: pinned) + today }
    }

    /// What a sidebar file holds.
    public struct Result: Equatable, Sendable {
        /// The Spaces in sidebar order.
        public var spaces: [Space]
        /// Each Arc profile folder's favorites (all pinned), in order. They belong to the
        /// profile, not to a Space: the app gives them to one Space of that folder.
        public var favorites: [String: [ImportedTab]]

        public init(spaces: [Space], favorites: [String: [ImportedTab]] = [:]) {
            self.spaces = spaces
            self.favorites = favorites
        }
    }

    private typealias Model = [String: Any]

    /// The Spaces in sidebar order and the favorites. Throws `Error.unreadable` if `data`
    /// isn't a sidebar file.
    public static func read(from data: Data) throws -> Result {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? Model else { throw Error.unreadable }
        let spaceModels: [(id: String, model: Model)]
        let itemModels: [(id: String, model: Model)]
        var order: [String] = []
        if let state = root["sidebarSyncState"] as? Model {
            spaceModels = models(in: state["spaceModels"])
            itemModels = models(in: state["items"])
            let container = state["container"] as? Model
            order = ((container?["value"] as? Model ?? container)?["orderedSpaceIDs"] as? [Any] ?? [])
                .compactMap { $0 as? String }
        } else if let containers = (root["sidebar"] as? Model)?["containers"] as? [Any],
                  let container = containers.lazy.compactMap({ $0 as? Model })
                      .first(where: { $0["spaces"] != nil && $0["items"] != nil }) {
            spaceModels = models(in: container["spaces"])
            itemModels = models(in: container["items"])
        } else {
            throw Error.unreadable
        }

        let items = Dictionary(itemModels.map { ($0.id, $0.model) }, uniquingKeysWith: { first, _ in first })
        // The spaces in `order` first, then any it doesn't list, as the file has them.
        let byID = Dictionary(spaceModels.map { ($0.id, $0.model) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        let orderedIDs = (order + spaceModels.map(\.id)).filter { byID[$0] != nil && seen.insert($0).inserted }

        // Favorites belong to an Arc profile, not to a Space.
        var favorites: [String: [ImportedTab]] = [:]
        var visitedFavorites: [String: Set<String>] = [:]
        for (id, model) in itemModels {
            let container = (model["data"] as? Model)?["itemContainer"] as? Model
            let topApps = (container?["containerType"] as? Model)?["topApps"] as? Model
            guard let profile = topApps?["_0"] as? Model, let directory = directory(of: profile) else { continue }
            favorites[directory, default: []] += walk(id, items: items, visited: &visitedFavorites[directory, default: []])
                .map { tab(from: $0, isPinned: true) }
        }

        let spaces: [Space] = orderedIDs.compactMap { id in
            let model = byID[id] ?? [:]
            // A Space whose folder name isn't a plain folder name is skipped.
            guard let profileDirectory = directory(of: model["profile"]) else { return nil }
            let custom = model["customInfo"] as? Model
            let iconType = custom?["iconType"] as? Model
            let emoji = iconType?["emoji_v2"] as? String
            let iconName = iconType?["icon"] as? String
            let windowTheme = custom?["windowTheme"] as? Model
            let palette = windowTheme?["primaryColorPalette"] as? Model
            let background = ((windowTheme?["background"] as? Model)?["single"] as? Model)?["_0"] as? Model
            let blended = (((((background?["style"] as? Model)?["color"] as? Model)?["_0"] as? Model)?[
                "blendedSingleColor"] as? Model)?["_0"] as? Model)

            var visited = Set<String>()
            var pinned: [ImportedNode] = []
            var today: [ImportedTab] = []
            let containers = containerIDs(of: model)
            if let id = containers.pinned, visited.insert(id).inserted {
                pinned = tree(id, items: items, visited: &visited)
            }
            if let id = containers.unpinned {
                today = walk(id, items: items, visited: &visited).map { tab(from: $0, isPinned: false) }
            }
            return Space(
                id: id, title: model["title"] as? String ?? "",
                icon: emoji.flatMap { $0.isEmpty ? nil : $0 },
                iconName: emoji.map(\.isEmpty) == false ? nil : iconName.flatMap { $0.isEmpty ? nil : $0 },
                color: hex(from: blended?["color"]) ?? hex(from: palette?["midTone"]),
                theme: background.map { theme(from: $0, modifiers: blended?["modifiers"] as? Model) },
                profileDirectory: profileDirectory, pinned: pinned, today: today
            )
        }
        return Result(spaces: spaces, favorites: favorites)
    }

    /// The models of an array that alternates an id string with an object, in order. The
    /// model is the object's `value`, or the object itself if it has none.
    private static func models(in value: Any?) -> [(id: String, model: Model)] {
        var result: [(id: String, model: Model)] = []
        var pendingID: String?
        for element in value as? [Any] ?? [] {
            if let id = element as? String {
                pendingID = id
            } else if let object = element as? Model {
                let model = object["value"] as? Model ?? object
                if let id = model["id"] as? String ?? pendingID { result.append((id, model)) }
                pendingID = nil
            }
        }
        return result
    }

    /// The ids `containerIDs` pairs with the words "pinned" and "unpinned", in either order.
    private static func containerIDs(of space: Model) -> (pinned: String?, unpinned: String?) {
        let values = (space["containerIDs"] as? [Any] ?? []).map { $0 as? String }
        var pinned: String?
        var unpinned: String?
        for (index, value) in values.enumerated() where index + 1 < values.count {
            if value == "pinned", pinned == nil { pinned = values[index + 1] }
            if value == "unpinned", unpinned == nil { unpinned = values[index + 1] }
        }
        return (pinned, unpinned)
    }

    /// The nodes under the item `id`, in order: a tab is a `.tab`, an Arc list (`data.list`)
    /// a `.folder` with its own nodes, and anything else (a container) is walked in place.
    /// Unknown ids, cycles and tabs whose URL isn't http, https or file are skipped.
    private static func tree(_ id: String, items: [String: Model], visited: inout Set<String>) -> [ImportedNode] {
        var nodes: [ImportedNode] = []
        for child in (items[id]?["childrenIds"] as? [Any] ?? []).compactMap({ $0 as? String }) {
            guard let item = items[child] else { continue }
            let data = item["data"] as? Model
            if data?["tab"] != nil {
                nodes += walk(child, items: items, visited: &visited).map { .tab(tab(from: $0, isPinned: true)) }
            } else if data?["list"] != nil {
                guard visited.insert(child).inserted else { continue }
                nodes.append(.folder(title: item["title"] as? String ?? "", children: tree(child, items: items, visited: &visited)))
            } else {
                guard visited.insert(child).inserted else { continue }
                nodes += tree(child, items: items, visited: &visited)
            }
        }
        return nodes
    }

    /// The theme of `windowTheme.background.single._0`: its content appearance ("light"
    /// or "dark", anything else is dark), `intensityFactor` and `noiseFactor` (clamped to
    /// 0…1). Missing parts take `ProfileTheme.newProfile`'s.
    private static func theme(from background: Model, modifiers: Model?) -> ProfileTheme {
        let defaults = ProfileTheme.newProfile
        func unit(_ value: Any?, _ fallback: Double) -> Double {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.isFinite else { return fallback }
            return min(max(number.doubleValue, 0), 1)
        }
        return ProfileTheme(
            appearance: (background["contentOverBackgroundAppearance"] as? String) == "light" ? .light : .dark,
            intensity: unit(modifiers?["intensityFactor"], defaults.intensity),
            grain: unit(modifiers?["noiseFactor"], defaults.grain),
            glass: defaults.glass
        )
    }

    /// The file name of an item's icon in Arc's `SidebarItemsFaviconCache` folder: the MD5
    /// of its id, lowercased, as 32 hex digits.
    public static func iconCacheName(forItemID id: String) -> String {
        Insecure.MD5.hash(data: Data(id.lowercased().utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The tabs under the item `id`, in order: a tab is emitted and anything else (a
    /// folder, a container) is walked in place. Unknown ids, cycles and tabs whose URL
    /// isn't http, https or file are skipped.
    private static func walk(_ id: String, items: [String: Model], visited: inout Set<String>) -> [Model] {
        guard visited.insert(id).inserted, let item = items[id] else { return [] }
        if let saved = (item["data"] as? Model)?["tab"] as? Model {
            guard let url = saved["savedURL"] as? String, HistoryStore.isRecorded(url) else { return [] }
            var tab = saved
            tab["title"] = item["title"]
            tab[arcIDKey] = id
            return [tab]
        }
        var tabs: [Model] = []
        for child in (item["childrenIds"] as? [Any] ?? []).compactMap({ $0 as? String }) {
            tabs += walk(child, items: items, visited: &visited)
        }
        return tabs
    }

    /// Where `walk` puts the item's id in the tab model it returns.
    private static let arcIDKey = "usun.arcItemID"

    /// A tab from `walk`: Arc's saved URL, page title and last use, with the user's own
    /// name for it (if any) under `title` and the item's id under `arcIDKey`.
    private static func tab(from saved: Model, isPinned: Bool) -> ImportedTab {
        let name = saved["title"] as? String
        let lastActive = (saved["timeLastActiveAt"] as? NSNumber).map {
            Date(timeIntervalSinceReferenceDate: $0.doubleValue)
        }
        return ImportedTab(
            url: saved["savedURL"] as? String ?? "", title: saved["savedTitle"] as? String ?? "",
            customTitle: name.flatMap { $0.isEmpty ? nil : $0 }, isPinned: isPinned, lastActive: lastActive,
            arcID: saved[arcIDKey] as? String
        )
    }

    /// "#rrggbb" from `{red, green, blue}` (0…1, clamped), or nil if a part is missing.
    static func hex(from value: Any?) -> String? {
        guard let color = value as? Model else { return nil }
        var hex = "#"
        for part in ["red", "green", "blue"] {
            guard let number = color[part] as? NSNumber, number.doubleValue.isFinite else { return nil }
            let level = Int((min(max(number.doubleValue, 0), 1) * 255).rounded())
            hex += String(format: "%02x", level)
        }
        return hex
    }

    /// The profile folder of Arc's profile object: `{"default": true}` is "Default", and
    /// `{"custom": {"_0": {"directoryBasename": …}}}` names its own. nil if that name
    /// isn't valid (`ChromiumData.isValidProfileDirectory`: empty, ".", "..", with "/" or
    /// ":"). Anything else is taken as the default profile.
    private static func directory(of value: Any?) -> String? {
        let custom = ((value as? Model)?["custom"] as? Model)?["_0"] as? Model
        if let name = custom?["directoryBasename"] as? String {
            return ChromiumData.isValidProfileDirectory(name) ? name : nil
        }
        return "Default"
    }
}
