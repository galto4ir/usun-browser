import Foundation

/// The UI-free part of one thing that can be imported (an Arc Space or a browser profile).
public struct ImportChoiceSummary: Equatable, Sendable, Identifiable {
    /// "arc:<spaceID>" or "chrome:Profile 1".
    public var id: String
    public var source: ImportSource
    /// "Work" or "Chrome – Person 1".
    public var title: String
    /// "Arc Space · 12 tabs" or "Browser profile".
    public var detail: String
    /// The icon as `ProfileIcon(stored:)` reads it, or nil (a letter).
    public var icon: String?
    /// An Arc Space (else a browser profile).
    public var isSpace: Bool

    public init(id: String, source: ImportSource, title: String, detail: String, icon: String?, isSpace: Bool) {
        self.id = id
        self.source = source
        self.title = title
        self.detail = detail
        self.icon = icon
        self.isSpace = isSpace
    }
}

/// One browser found on this Mac, as a tile of the "Bring your stuff over" step.
public struct ImportTile: Equatable, Sendable, Identifiable {
    public var source: ImportSource
    /// Its items' ids, in the order they were found.
    public var itemIDs: [String]
    /// "3 Spaces", "1 Space", "2 profiles", "1 profile".
    public var detail: String

    public var id: String { source.rawValue }
    public var title: String { source.displayName }
}

/// Pure helpers of the welcome and import card.
public enum ImportFlow {
    /// One tile per browser, in `ImportSource.allCases` order; browsers with no items are left out.
    public static func tiles(from items: [ImportChoiceSummary]) -> [ImportTile] {
        ImportSource.allCases.compactMap { source in
            let own = items.filter { $0.source == source }
            guard !own.isEmpty else { return nil }
            let spaces = own.allSatisfy(\.isSpace)
            let noun = spaces ? (own.count == 1 ? "Space" : "Spaces") : (own.count == 1 ? "profile" : "profiles")
            return ImportTile(source: source, itemIDs: own.map(\.id), detail: "\(own.count) \(noun)")
        }
    }

    /// "Import 1 Profile", "Import 5 Profiles"; "Import" when nothing is chosen.
    public static func importButtonTitle(count: Int) -> String {
        switch count {
        case 0: return "Import"
        case 1: return "Import 1 Profile"
        default: return "Import \(count) Profiles"
        }
    }
}

/// Which items are chosen. A tile is chosen while any of its items is.
public struct ImportSelection: Equatable, Sendable {
    public let tiles: [ImportTile]
    public private(set) var chosen: Set<String>

    /// Everything starts chosen.
    public init(tiles: [ImportTile]) {
        self.tiles = tiles
        chosen = Set(tiles.flatMap(\.itemIDs))
    }

    public var count: Int { chosen.count }

    /// The chosen ids in the order the items were found.
    public var orderedChosen: [String] { tiles.flatMap(\.itemIDs).filter(chosen.contains) }

    public func isChosen(tile: ImportTile) -> Bool { tile.itemIDs.contains(where: chosen.contains) }

    public func isChosen(item id: String) -> Bool { chosen.contains(id) }

    /// A chosen tile turns all its items off; an unchosen one turns them all on.
    public mutating func toggle(tile: ImportTile) {
        if isChosen(tile: tile) {
            chosen.subtract(tile.itemIDs)
        } else {
            chosen.formUnion(tile.itemIDs)
        }
    }

    public mutating func set(item id: String, on: Bool) {
        if on { chosen.insert(id) } else { chosen.remove(id) }
    }
}
