import Foundation

/// One page a profile visited: its latest title, how often and when it was last visited.
public struct HistoryEntry: Equatable, Sendable, Identifiable {
    public var id: Int64
    public var profileID: String
    public var url: String
    public var title: String
    public var visitCount: Int
    public var lastVisit: Date

    public init(id: Int64, profileID: String, url: String, title: String, visitCount: Int, lastVisit: Date) {
        self.id = id
        self.profileID = profileID
        self.url = url
        self.title = title
        self.visitCount = visitCount
        self.lastVisit = lastVisit
    }
}

/// Each profile's browsing history in `app.sqlite`, searchable by any part of a title or
/// URL (FTS5 trigram index `history_fts`, kept in step by triggers). Use it from the main
/// thread, like `BrowserStore` (it shares its database).
public final class HistoryStore {
    private let database: Database

    /// History older than this is pruned at launch.
    public static let retention: TimeInterval = 365 * 24 * 3600

    init(database: Database) {
        self.database = database
    }

    /// Pages worth remembering (in the history, as bookmarks): http, https and file. Never
    /// about:, data:, view-source: or Chromium's own pages.
    public static func isRecorded(_ url: String) -> Bool {
        guard let scheme = URL(string: url)?.scheme?.lowercased() else { return false }
        return ["http", "https", "file"].contains(scheme)
    }

    /// A visit to `url` at `date`: adds it, or counts one more visit. A non-empty `title`
    /// replaces the saved one; an empty one keeps it. Credentials in the URL are not saved.
    public func recordVisit(profileID: String, url: String, title: String, at date: Date) throws {
        guard Self.isRecorded(url) else { return }
        let url = URLCredentials.removed(from: url)
        try database.query("""
            INSERT INTO history (profile_id, url, title, visit_count, last_visit) VALUES (?, ?, ?, 1, ?)
            ON CONFLICT(profile_id, url) DO UPDATE SET
              visit_count = visit_count + 1,
              last_visit = excluded.last_visit,
              title = CASE WHEN excluded.title = '' THEN title ELSE excluded.title END
            """, [.text(profileID), .text(url), .text(title), .real(date.timeIntervalSinceReferenceDate)])
    }

    /// The page's title, once it has one (pages get their title after the visit starts).
    public func updateTitle(profileID: String, url: String, title: String) throws {
        guard !title.isEmpty else { return }
        let url = URLCredentials.removed(from: url)
        try database.query(
            "UPDATE history SET title = ? WHERE profile_id = ? AND url = ? AND title != ?",
            [.text(title), .text(profileID), .text(url), .text(title)]
        )
    }

    /// How many imported visits are written per transaction.
    static let importChunkSize = 5_000

    /// Adds imported visits, in transactions of `importChunkSize` rows (a failure leaves
    /// the chunks before it). A page already in the history keeps the larger visit count
    /// and the later visit; the imported title replaces its title only if it isn't empty
    /// and the page had none or the imported visit is the later one. Pages that aren't
    /// http, https or file are skipped, and credentials in a URL are not saved. Returns
    /// how many distinct rows were written.
    @discardableResult
    public func importEntries(_ visits: [ImportedVisit], profileID: String) throws -> Int {
        let recorded = visits.filter { Self.isRecorded($0.url) }
        var written: Set<String> = []
        for start in stride(from: 0, to: recorded.count, by: Self.importChunkSize) {
            try database.transaction {
                for visit in recorded[start..<min(start + Self.importChunkSize, recorded.count)] {
                    let url = URLCredentials.removed(from: visit.url)
                    // The SET expressions see the row as it was before this update.
                    try database.query("""
                        INSERT INTO history (profile_id, url, title, visit_count, last_visit) VALUES (?, ?, ?, ?, ?)
                        ON CONFLICT(profile_id, url) DO UPDATE SET
                          visit_count = max(visit_count, excluded.visit_count),
                          last_visit = max(last_visit, excluded.last_visit),
                          title = CASE WHEN excluded.title != '' AND (title = '' OR excluded.last_visit > last_visit)
                                  THEN excluded.title ELSE title END
                        """, [.text(profileID), .text(url), .text(visit.title),
                              .integer(Int64(max(visit.visitCount, 1))), .real(visit.lastVisit.timeIntervalSinceReferenceDate)])
                    written.insert(url)
                }
            }
        }
        return written.count
    }

    public func entry(profileID: String, url: String) throws -> HistoryEntry? {
        BrowserStore.decode(try database.query(
            "SELECT * FROM history WHERE profile_id = ? AND url = ?", [.text(profileID), .text(url)]
        ), Self.entry).first
    }

    /// The profile's entries containing every word of `query` in their title or URL (any
    /// case), most recently visited first. Words of 3+ characters use the index; shorter
    /// ones are matched with LIKE.
    public func search(profileID: String, query: String, limit: Int) throws -> [HistoryEntry] {
        let words = SearchText.words(query)
        guard !words.isEmpty, limit > 0 else { return [] }
        let indexed = words.filter(SearchText.isIndexable)
        let filter = SearchText.likeFilter(words.filter { !SearchText.isIndexable($0) }, title: "h.title", url: "h.url")
        let rows: [Row]
        if indexed.isEmpty {
            rows = try database.query(
                "SELECT h.* FROM history h WHERE h.profile_id = ?\(filter.sql) ORDER BY h.last_visit DESC, h.id DESC LIMIT ?",
                [.text(profileID)] + filter.arguments + [.integer(Int64(limit))]
            )
        } else {
            rows = try database.query("""
                SELECT h.* FROM history_fts JOIN history h ON h.id = history_fts.rowid
                WHERE history_fts MATCH ? AND h.profile_id = ?\(filter.sql)
                ORDER BY h.last_visit DESC, h.id DESC LIMIT ?
                """, [.text(SearchText.ftsQuery(indexed)), .text(profileID)] + filter.arguments
                    + [.integer(Int64(limit))])
        }
        return BrowserStore.decode(rows, Self.entry)
    }

    /// The profile's entries, most recently visited first, after `before` (the last entry
    /// of the previous page; nil: from the newest).
    public func entries(profileID: String, before: HistoryEntry?, limit: Int) throws -> [HistoryEntry] {
        guard limit > 0 else { return [] }
        var sql = "SELECT * FROM history WHERE profile_id = ?"
        var arguments: [SQLValue] = [.text(profileID)]
        if let before {
            let time = before.lastVisit.timeIntervalSinceReferenceDate
            sql += " AND (last_visit < ? OR (last_visit = ? AND id < ?))"
            arguments += [.real(time), .real(time), .integer(before.id)]
        }
        sql += " ORDER BY last_visit DESC, id DESC LIMIT ?"
        return BrowserStore.decode(try database.query(sql, arguments + [.integer(Int64(limit))]), Self.entry)
    }

    /// Forgets these entries of the profile (the History page's ✕ and Delete).
    public func delete(profileID: String, ids: [Int64]) throws {
        guard !ids.isEmpty else { return }
        let marks = Array(repeating: "?", count: ids.count).joined(separator: ", ")
        try database.query("DELETE FROM history WHERE profile_id = ? AND id IN (\(marks))",
                           [.text(profileID)] + ids.map { .integer($0) })
    }

    /// Forgets the profile's pages last visited at or after `date` (Clear › Last Hour, Today).
    public func delete(profileID: String, since date: Date) throws {
        try database.query("DELETE FROM history WHERE profile_id = ? AND last_visit >= ?",
                           [.text(profileID), .real(date.timeIntervalSinceReferenceDate)])
    }

    /// Forgets the profile's whole history (History › Clear History…).
    public func clear(profileID: String) throws {
        try database.query("DELETE FROM history WHERE profile_id = ?", [.text(profileID)])
    }

    /// Forgets every profile's visits before `date` (at launch: `retention`).
    public func prune(before date: Date) throws {
        try database.query("DELETE FROM history WHERE last_visit < ?", [.real(date.timeIntervalSinceReferenceDate)])
    }

    static func entry(_ row: Row) throws -> HistoryEntry {
        guard let id = row.integer("id") else { throw BrowserStore.UnreadableRow(description: "id is not an integer") }
        return HistoryEntry(
            id: id, profileID: try BrowserStore.text(row, "profile_id"), url: try BrowserStore.text(row, "url"),
            title: try BrowserStore.text(row, "title"), visitCount: try BrowserStore.integer(row, "visit_count"),
            lastVisit: try BrowserStore.date(row, "last_visit")
        )
    }
}

// The start page's sites (here, for the store's private database).
extension HistoryStore {
    /// The profile's most visited sites for the start page: one per host (its most visited
    /// page), http and https only, most visits first.
    public func topSites(profileID: String, limit: Int) throws -> [TopSite] {
        guard limit > 0 else { return [] }
        let rows = try database.query("""
            SELECT * FROM history WHERE profile_id = ? AND (url LIKE 'http://%' OR url LIKE 'https://%')
            ORDER BY visit_count DESC, last_visit DESC LIMIT ?
            """, [.text(profileID), .integer(Int64(limit * 12))])
        var seen = Set<String>()
        var sites: [TopSite] = []
        for entry in BrowserStore.decode(rows, Self.entry) {
            guard var host = URL(string: entry.url)?.host?.lowercased(), !host.isEmpty else { continue }
            if host.hasPrefix("www.") { host.removeFirst(4) }
            guard seen.insert(host).inserted else { continue }
            let title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
            sites.append(TopSite(url: entry.url, host: host,
                                 title: title.isEmpty ? TopSite.name(host: host) : title,
                                 visitCount: entry.visitCount))
            if sites.count == limit { break }
        }
        return sites
    }
}
