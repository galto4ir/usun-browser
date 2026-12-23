import Foundation

extension CommandBarItem {
    /// What the item adds after the typed text ("ins" → "truments"): the rest of its title
    /// or address, whichever starts with it; "" when all of it is typed. Nil if neither does.
    public func completion(of typed: String) -> String? {
        texts.lazy.compactMap { Self.rest(of: $0, after: typed) }.first
    }

    /// What can be filled in, best first. Pages in the history go by address: their titles
    /// are often a long line about one article.
    private var texts: [String] {
        switch self {
        case .openTab(let tab), .archivedTab(let tab):
            guard !tab.url.isEmpty, tab.url != "about:blank" else { return [] }
            return [tab.displayTitle, CommandBarRanker.displayURL(tab.url)]
        case .bookmark(let bookmark): return [bookmark.title, CommandBarRanker.displayURL(bookmark.url)]
        case .history(let entry): return [CommandBarRanker.displayURL(entry.url), entry.title]
        case .go(let url): return [CommandBarRanker.displayURL(url.absoluteString)]
        case .command(let command): return [command.title]
        case .search: return []
        }
    }

    static func rest(of text: String, after typed: String) -> String? {
        let typed = typed.drop(while: \.isWhitespace)
        guard !typed.isEmpty, text.count >= typed.count,
              SearchText.fold(String(text.prefix(typed.count))) == SearchText.fold(String(typed)) else { return nil }
        return String(text.dropFirst(typed.count))
    }
}

extension CommandBarRanker {
    /// The results for a field that fills in the best match as you type (Spotlight). With
    /// `completes` (a character was just typed, not deleted or pasted), the best item that
    /// starts with the text comes first. `searchFirst`: otherwise the search does, rather
    /// than a page that merely contains the words.
    public func results(for query: String, in sources: CommandBarSources, now: Date,
                        completes: Bool, searchFirst: Bool = false) -> [CommandBarItem] {
        var items = results(for: query, in: sources, now: now)
        if completes, let hit = topHit(for: query, among: items, in: sources, now: now) {
            items.removeAll { $0.id == hit.id }
            items.insert(hit, at: 0)
        } else if searchFirst, case .search? = items.last {
            items.insert(items.removeLast(), at: 0)
        }
        return items
    }

    /// The item to fill in: an open tab, a bookmark, the most visited site, a page of it,
    /// then anything else that starts with the text (commands last: a word and Return
    /// should rather open a page than run one).
    private func topHit(for query: String, among items: [CommandBarItem], in sources: CommandBarSources,
                        now: Date) -> CommandBarItem? {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains("://"), !typed.hasPrefix("/") else { return nil }
        let isAddress = resolver.isAddress(typed)
        if isAddress, isKnown(typed, in: sources) { return nil }
        // A whole address stays as typed, unless its last word goes on ("github.co|m").
        let fits = { (item: CommandBarItem) -> Bool in
            guard let rest = item.completion(of: query) else { return false }
            return !isAddress || rest.first?.isLetter == true
        }
        func first(where matches: (CommandBarItem) -> Bool) -> CommandBarItem? {
            items.first { matches($0) && fits($0) }
        }
        if let tab = first(where: { if case .openTab(let tab) = $0 {
            return sources.currentProfileTabs.contains { $0.id == tab.id } } else { return false } }) { return tab }
        if let bookmark = first(where: { if case .bookmark = $0 { true } else { false } }) { return bookmark }
        if let site = topSite(typed, in: sources.history, now: now), fits(site) { return site }
        return first {
            switch $0 {
            case .go, .search, .command: false
            default: true
            }
        } ?? first { if case .command = $0 { true } else { false } }
    }

    /// Whether `typed` is a site or page the user has already been to.
    private func isKnown(_ typed: String, in sources: CommandBarSources) -> Bool {
        let key = Self.key(typed)
        let urls = sources.currentProfileTabs.map(\.url) + sources.bookmarks.map(\.url) + sources.history.map(\.url)
        return urls.contains { url in
            Self.key(url) == key || Self.site(url).map { Self.key($0.absoluteString) == key } == true
        }
    }

    /// The most visited site whose address starts with `typed`: its own history entry, or
    /// its front page.
    private func topSite(_ typed: String, in history: [HistoryEntry], now: Date) -> CommandBarItem? {
        guard !typed.contains("/") else { return nil }
        var scores: [String: (site: URL, score: Int, order: Int)] = [:]
        for (order, entry) in history.enumerated() {
            guard let site = Self.site(entry.url),
                  CommandBarItem.rest(of: Self.displayURL(site.absoluteString), after: typed) != nil else { continue }
            let score = entry.visitCount + Self.recency(entry.lastVisit, now: now)
            let key = Self.key(site.absoluteString)
            scores[key] = scores[key].map { ($0.site, $0.score + score, $0.order) } ?? (site, score, order)
        }
        guard let best = scores.max(by: { ($0.value.score, -$0.value.order) < ($1.value.score, -$1.value.order) })
        else { return nil }
        return history.first { Self.key($0.url) == best.key }.map(CommandBarItem.history) ?? .go(best.value.site)
    }

    /// "https://github.com" for any web page there (with its port).
    private static func site(_ url: String) -> URL? {
        guard let parts = URLComponents(string: url), let scheme = parts.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = parts.host, !host.isEmpty else { return nil }
        var site = URLComponents()
        site.scheme = scheme
        site.host = host
        site.port = parts.port
        return site.url
    }
}
