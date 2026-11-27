import Foundation

/// The web search used for anything typed that isn't an address: Google by default,
/// DuckDuckGo or Brave Search (spec §6.4). Saved as its raw value (`SettingKey.searchEngine`).
public enum SearchEngine: String, Sendable, CaseIterable {
    case google
    case duckDuckGo
    case brave

    public static let `default` = SearchEngine.google

    /// The engine saved in the settings; Google if none or unknown.
    public init(setting: String?) {
        self = setting.flatMap(SearchEngine.init(rawValue:)) ?? .default
    }

    public var displayName: String {
        switch self {
        case .google: "Google"
        case .duckDuckGo: "DuckDuckGo"
        case .brave: "Brave Search"
        }
    }

    public func searchURL(for query: String) -> URL {
        var components: URLComponents
        switch self {
        case .google: components = URLComponents(string: "https://www.google.com/search")!
        case .duckDuckGo: components = URLComponents(string: "https://duckduckgo.com/")!
        case .brave: components = URLComponents(string: "https://search.brave.com/search")!
        }
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url!
    }
}
