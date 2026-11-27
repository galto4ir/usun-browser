import Foundation

/// A page a profile bookmarked (Bookmarks › Bookmark This Page, or imported in Plan 5).
public struct BookmarkRecord: Equatable, Sendable, Identifiable {
    public var id: String
    public var profileID: String
    public var url: String
    public var title: String
    public var created: Date

    public init(id: String = UUID().uuidString.lowercased(), profileID: String, url: String, title: String, created: Date) {
        self.id = id
        self.profileID = profileID
        self.url = url
        self.title = title
        self.created = created
    }
}

/// Each profile's bookmarks in `app.sqlite`: one per URL. Use it from the main thread.
public final class BookmarkStore {
    private let database: Database

    init(database: Database) {
        self.database = database
    }

    /// Adds a bookmark. If the profile already has one for this URL, that one just takes
    /// the new title (and keeps its id and date). Credentials in the URL are not saved.
    public func add(_ bookmark: BookmarkRecord) throws {
        let url = URLCredentials.removed(from: bookmark.url)
        try database.query("""
            INSERT INTO bookmarks (id, profile_id, url, title, created) VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(profile_id, url) DO UPDATE SET title = excluded.title
            """, [.text(bookmark.id), .text(bookmark.profileID), .text(url), .text(bookmark.title),
                  .real(bookmark.created.timeIntervalSinceReferenceDate)])
    }

    public func remove(profileID: String, url: String) throws {
        let url = URLCredentials.removed(from: url)
        try database.query("DELETE FROM bookmarks WHERE profile_id = ? AND url = ?", [.text(profileID), .text(url)])
    }

    public func isBookmarked(profileID: String, url: String) throws -> Bool {
        let url = URLCredentials.removed(from: url)
        return !(try database.query(
            "SELECT 1 FROM bookmarks WHERE profile_id = ? AND url = ?", [.text(profileID), .text(url)]
        )).isEmpty
    }

    /// The profile's bookmarks, newest first.
    public func all(profileID: String) throws -> [BookmarkRecord] {
        BrowserStore.decode(try database.query(
            "SELECT * FROM bookmarks WHERE profile_id = ? ORDER BY created DESC, id", [.text(profileID)]
        ), Self.bookmark)
    }

    /// The profile's bookmarks containing every word of `query` in their title or URL,
    /// newest first.
    public func search(profileID: String, query: String, limit: Int) throws -> [BookmarkRecord] {
        let words = SearchText.words(query)
        guard !words.isEmpty, limit > 0 else { return [] }
        let filter = SearchText.likeFilter(words, title: "title", url: "url")
        return BrowserStore.decode(try database.query(
            "SELECT * FROM bookmarks WHERE profile_id = ?\(filter.sql) ORDER BY created DESC, id LIMIT ?",
            [.text(profileID)] + filter.arguments + [.integer(Int64(limit))]
        ), Self.bookmark)
    }

    static func bookmark(_ row: Row) throws -> BookmarkRecord {
        BookmarkRecord(
            id: try BrowserStore.text(row, "id"), profileID: try BrowserStore.text(row, "profile_id"),
            url: try BrowserStore.text(row, "url"), title: try BrowserStore.text(row, "title"),
            created: try BrowserStore.date(row, "created")
        )
    }
}
