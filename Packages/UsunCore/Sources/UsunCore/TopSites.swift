import Foundation

/// A site on the start page: a profile's most visited web page on one host.
public struct TopSite: Equatable, Sendable {
    public var url: String
    /// The host without "www.".
    public var host: String
    /// The page's title, else a name made from the host.
    public var title: String
    public var visitCount: Int

    /// "news.ycombinator.com" → "Ycombinator", "github.com" → "Github".
    public static func name(host: String) -> String {
        let labels = host.split(separator: ".")
        let label = labels.count >= 2 ? labels[labels.count - 2] : labels.first ?? Substring(host)
        return label.prefix(1).uppercased() + label.dropFirst()
    }
}
