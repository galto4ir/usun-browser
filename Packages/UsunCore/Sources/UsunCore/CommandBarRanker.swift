import Foundation

/// A command the command bar can run (spec §6.4). The app decides which ones are
/// available now and their titles ("Hide Sidebar" or "Show Sidebar").
public struct CommandBarCommand: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    /// Other words that find it.
    public let keywords: [String]
    /// Its menu shortcut, shown at the right of its row ("⌘S"), or "".
    public let shortcut: String

    public init(id: String, title: String, keywords: [String] = [], shortcut: String = "") {
        self.id = id
        self.title = title
        self.keywords = keywords
        self.shortcut = shortcut
    }
}

/// What the command bar searches for one query, gathered by the app.
public struct CommandBarSources: Sendable {
    /// The shown profile's open tabs (this window's).
    public var currentProfileTabs: [TabRecord] = []
    /// The other profiles' open tabs.
    public var otherProfileTabs: [TabRecord] = []
    /// The shown profile's archived tabs matching the query.
    public var archivedTabs: [TabRecord] = []
    public var bookmarks: [BookmarkRecord] = []
    public var history: [HistoryEntry] = []
    public var commands: [CommandBarCommand] = []
    /// Tabs never offered to switch to: the one being edited (⌘L), or the tabs of the
    /// split an empty pane is being added to.
    public var excludedTabIDs: Set<String> = []

    public init() {}
}

/// One row of the command bar.
public enum CommandBarItem: Equatable, Sendable, Identifiable {
    case command(CommandBarCommand)
    /// An open tab; its `profileID` tells whether it is in another profile.
    case openTab(TabRecord)
    case archivedTab(TabRecord)
    case bookmark(BookmarkRecord)
    case history(HistoryEntry)
    /// "Go to" the address typed.
    case go(URL)
    /// "Search <engine> for" what was typed.
    case search(query: String, url: URL)

    public var id: String {
        switch self {
        case .command(let command): "command:\(command.id)"
        case .openTab(let tab): "tab:\(tab.id)"
        case .archivedTab(let tab): "archived:\(tab.id)"
        case .bookmark(let bookmark): "bookmark:\(bookmark.id)"
        case .history(let entry): "history:\(entry.id)"
        case .go(let url): "go:\(url.absoluteString)"
        case .search(_, let url): "search:\(url.absoluteString)"
        }
    }
}

/// Orders what the command bar shows for a query (spec §6.4). For a non-empty query:
/// "Go to" (if it is an address), this profile's open tabs, matching commands, other
/// profiles' open tabs, archived tabs, bookmarks, history, then "Search" (if it is not
/// an address). Commands come after this profile's tabs so that typing a command's word
/// and Return ("close") picks a matching tab rather than running it; a query shorter than
/// 2 characters shows no commands. Every word must match a title or address; within a group the better
/// match (and the more recent or frequent use) comes first. A URL already shown as an
/// open tab isn't repeated lower down. An empty query shows this profile's open tabs.
public struct CommandBarRanker: Sendable {
    public struct Limits: Sendable {
        public var commands = 3
        public var currentTabs = 6
        public var otherTabs = 3
        public var archived = 3
        public var bookmarks = 4
        public var history = 6
        public var emptyQueryTabs = 8
    }

    public var resolver: AddressResolver
    public var limits = Limits()

    public init(resolver: AddressResolver) {
        self.resolver = resolver
    }

    public func results(for query: String, in sources: CommandBarSources, now: Date) -> [CommandBarItem] {
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // Addresses are scored without "https://" and "www.": so are the words ("https://github.com/x"
        // typed, pasted or prefilled by ⌘L matches the tab at github.com/x).
        let words = SearchText.words(input).map { word in
            let address = Self.displayURL(word)
            return SearchText.fold(address.isEmpty ? word : address)
        }
        let tabs = sources.currentProfileTabs.filter { !sources.excludedTabIDs.contains($0.id) }
        guard !words.isEmpty else {
            return tabs.sorted { $0.lastActive > $1.lastActive }.prefix(limits.emptyQueryTabs).map { .openTab($0) }
        }

        let tabScore: (TabRecord) -> Int? = { tab in
            Self.score(words, title: tab.displayTitle, url: tab.url).map { $0 + Self.recency(tab.lastActive, now: now) }
        }
        let current = Array(Self.ranked(tabs, tabScore).prefix(limits.currentTabs))
        let others = Array(Self.ranked(sources.otherProfileTabs.filter { !sources.excludedTabIDs.contains($0.id) }, tabScore)
            .prefix(limits.otherTabs))
        var seen = Set((current + others).map { Self.key($0.url) })
        // Keeps the best `limit` items whose URL isn't shown yet, and marks theirs as shown.
        func fresh<T>(_ ranked: [T], url: (T) -> String, limit: Int) -> [T] {
            var kept: [T] = []
            for item in ranked where kept.count < limit {
                if seen.insert(Self.key(url(item))).inserted { kept.append(item) }
            }
            return kept
        }
        let archived = fresh(Self.ranked(sources.archivedTabs, tabScore), url: \.url, limit: limits.archived)
        let bookmarks = fresh(Self.ranked(sources.bookmarks) { bookmark in
            Self.score(words, title: bookmark.title, url: bookmark.url)
        }, url: \.url, limit: limits.bookmarks)
        let history = fresh(Self.ranked(sources.history) { entry in
            Self.score(words, title: entry.title, url: entry.url)
                .map { $0 + min(entry.visitCount, 20) + Self.recency(entry.lastVisit, now: now) }
        }, url: \.url, limit: limits.history)
        let commands = input.count < 2 ? []
            : sources.commands.filter { Self.matches(words, $0) }.prefix(limits.commands)

        let address = resolver.isAddress(input) ? resolver.resolve(input) : nil
        var items: [CommandBarItem] = []
        if let address { items.append(.go(address)) }
        items += current.map(CommandBarItem.openTab)
        items += commands.map(CommandBarItem.command)
        items += others.map(CommandBarItem.openTab)
        items += archived.map(CommandBarItem.archivedTab)
        items += bookmarks.map(CommandBarItem.bookmark)
        items += history.map(CommandBarItem.history)
        if address == nil, let url = resolver.resolve(input) {
            items.append(.search(query: input, url: url))
        }
        return items
    }

    /// A URL as people read it: without "https://", "http://", "www." and a final "/".
    public static func displayURL(_ url: String) -> String {
        if let page = InternalPage(url: url) { return page.url }
        var text = url
        for prefix in ["https://", "http://"] where text.lowercased().hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            break
        }
        if text.lowercased().hasPrefix("www.") { text = String(text.dropFirst(4)) }
        if text.hasSuffix("/") { text.removeLast() }
        return text
    }

    /// Two URLs with the same key are the same page for the command bar.
    static func key(_ url: String) -> String {
        SearchText.fold(displayURL(url))
    }

    /// How well every (folded) word matches; nil if a word matches neither the title nor
    /// the address. Per word: the start of the title or address 40, the start of a title
    /// word 25, of an address word 15, inside the title 10, inside the address 8.
    static func score(_ words: [String], title: String, url: String) -> Int? {
        let title = SearchText.fold(title)
        let address = SearchText.fold(displayURL(url))
        let titleWords = title.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let addressWords = address.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        var total = 0
        for word in words {
            if title.hasPrefix(word) || address.hasPrefix(word) {
                total += 40
            } else if titleWords.contains(where: { $0.hasPrefix(word) }) {
                total += 25
            } else if addressWords.contains(where: { $0.hasPrefix(word) }) {
                total += 15
            } else if title.contains(word) {
                total += 10
            } else if address.contains(word) {
                total += 8
            } else {
                return nil
            }
        }
        return total
    }

    /// Recent use: within a day 20, a week 10, a month 5.
    static func recency(_ date: Date, now: Date) -> Int {
        let age = now.timeIntervalSince(date)
        if age < 86_400 { return 20 }
        if age < 7 * 86_400 { return 10 }
        if age < 30 * 86_400 { return 5 }
        return 0
    }

    /// The items that match, best first (equal scores keep their order).
    static func ranked<T>(_ items: [T], _ score: (T) -> Int?) -> [T] {
        items.enumerated()
            .compactMap { index, item in score(item).map { (index: index, item: item, score: $0) } }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
            .map { $0.item }
    }

    /// A command matches when every word starts a word of its title or is a whole
    /// keyword ("side" finds Hide Sidebar by its title, "crea" doesn't find "create").
    static func matches(_ words: [String], _ command: CommandBarCommand) -> Bool {
        let names = { (text: String) in SearchText.fold(text).split(whereSeparator: { !$0.isLetter && !$0.isNumber }) }
        let titleWords = names(command.title)
        let keywords = command.keywords.flatMap(names)
        return words.allSatisfy { word in
            titleWords.contains { $0.hasPrefix(word) } || keywords.contains { $0 == word }
        }
    }
}
