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

    /// One row's counts when done: "18 tabs · 412 bookmarks · 3,210 history entries · 29 cookies".
    public static func countsLine(_ profile: ImportSummary.Profile) -> String {
        let line = join([
            counted(profile.tabs, "tab"), counted(profile.bookmarks, "bookmark"),
            counted(profile.history, "history entry", plural: "history entries"),
            counted(profile.cookiesImported, "cookie"), counted(profile.passwordsImported, "password"),
        ])
        return line.isEmpty ? "Nothing to bring over" : line
    }

    /// "1 tab", "12 tabs", "5,210 cookies"; nil for zero.
    static func counted(_ count: Int, _ noun: String, plural: String? = nil) -> String? {
        guard count > 0 else { return nil }
        let number = NumberFormatter.localizedString(from: NSNumber(value: count), number: .decimal)
        return "\(number) \(count == 1 ? noun : plural ?? noun + "s")"
    }

    static func join(_ parts: [String?]) -> String {
        parts.compactMap { $0 }.joined(separator: " · ")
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
        guard tiles.contains(where: { $0.itemIDs.contains(id) }) else { return }
        if on { chosen.insert(id) } else { chosen.remove(id) }
    }
}

/// Where one item of a running import is. Reported by the app's ImportController.
public enum ImportStage: Equatable, Sendable {
    case waiting, readingBookmarks, readingHistory, readingCookies, readingPasswords, saving, writingCookies, done, failed

    /// How far its progress bar is.
    public var progress: Double {
        switch self {
        case .waiting: return 0
        case .readingBookmarks: return 0.2
        case .readingHistory: return 0.4
        case .readingCookies: return 0.55
        case .readingPasswords: return 0.7
        case .saving: return 0.8
        case .writingCookies: return 0.9
        case .done, .failed: return 1
        }
    }

    /// Its status line while running ("Reading logins…"); done and failed rows show their
    /// counts or problems instead.
    public var status: String {
        switch self {
        case .waiting: return "Waiting"
        case .readingBookmarks: return "Reading bookmarks…"
        case .readingHistory: return "Reading history…"
        case .readingCookies: return "Reading logins…"
        case .readingPasswords: return "Reading passwords…"
        case .saving: return "Saving…"
        case .writingCookies: return "Bringing logins…"
        case .done: return "Done"
        case .failed: return "Not imported"
        }
    }

    /// Shows a spinner.
    public var isRunning: Bool {
        switch self {
        case .waiting, .done, .failed: return false
        case .readingBookmarks, .readingHistory, .readingCookies, .readingPasswords, .saving, .writingCookies: return true
        }
    }
}

/// What the import brought over: Profiles, tabs, bookmarks and history over the Profiles it created;
/// saved passwords over every item read.
public struct ImportTotals: Equatable, Sendable {
    public var profiles = 0
    public var tabs = 0
    public var bookmarks = 0
    public var history = 0
    public var savedPasswords = 0
    public var passwordsImported = 0

    public init(summary: ImportSummary) {
        for profile in summary.profiles {
            savedPasswords += profile.savedPasswords
            guard !profile.profileID.isEmpty else { continue }
            profiles += 1
            tabs += profile.tabs
            bookmarks += profile.bookmarks
            history += profile.history
            passwordsImported += profile.passwordsImported
        }
    }

    /// "41 tabs · 1,028 bookmarks · 9,400 history entries", zeros left out; "" when all are zero.
    public var line: String {
        ImportFlow.join([
            ImportFlow.counted(tabs, "tab"), ImportFlow.counted(bookmarks, "bookmark"),
            ImportFlow.counted(history, "history entry", plural: "history entries"),
            ImportFlow.counted(passwordsImported, "password"),
        ])
    }
}
