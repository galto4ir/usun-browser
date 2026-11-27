import Foundation

/// Shared rules for matching what the user typed against titles and URLs.
public enum SearchText {
    /// The words of a query, split on whitespace.
    public static func words(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// `value` folded for comparison: any case, no diacritics ("München" → "munchen").
    public static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// A LIKE pattern for `word` anywhere, with `\` escaping LIKE's own `%`, `_` and `\`.
    static func likePattern(_ word: String) -> String {
        let escaped = word
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        return "%" + escaped + "%"
    }

    /// SQL that requires every word in `title` or `url` (column expressions), as
    /// " AND (title LIKE ? ESCAPE '\' OR url LIKE ? ESCAPE '\')" per word, and its arguments.
    static func likeFilter(_ words: [String], title: String, url: String) -> (sql: String, arguments: [SQLValue]) {
        var sql = ""
        var arguments: [SQLValue] = []
        for word in words {
            sql += " AND (\(title) LIKE ? ESCAPE '\\' OR \(url) LIKE ? ESCAPE '\\')"
            let pattern = likePattern(word)
            arguments += [.text(pattern), .text(pattern)]
        }
        return (sql, arguments)
    }

    /// An FTS5 query requiring every word, each a quoted phrase so that its punctuation
    /// and words like AND or NOT are taken literally.
    static func ftsQuery(_ words: [String]) -> String {
        words.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: " AND ")
    }

    /// Words a trigram index can find: 3 characters or more.
    static func isIndexable(_ word: String) -> Bool {
        word.unicodeScalars.count >= 3
    }
}
