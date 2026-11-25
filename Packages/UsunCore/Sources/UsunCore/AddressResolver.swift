import Foundation

public enum SearchEngine: String, Sendable, CaseIterable {
    case google
    case duckDuckGo
    case brave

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

/// Turns what the user typed in the address field into a URL to load.
/// Rules: known scheme → as is; localhost/IPv4 → http://; something.tld → https://; anything else → web search.
public struct AddressResolver: Sendable {
    public var searchEngine: SearchEngine

    private static let schemes: Set<String> = ["http", "https", "file", "about", "data", "view-source"]

    public init(searchEngine: SearchEngine = .google) {
        self.searchEngine = searchEngine
    }

    /// View Source for the page at `pageURL`: `view-source:` + the URL, for web and file
    /// pages only (nil for a blank page, a source view, data: and other schemes).
    public static func viewSourceURL(for pageURL: String) -> URL? {
        guard let scheme = URL(string: pageURL)?.scheme?.lowercased(),
              ["http", "https", "file"].contains(scheme)
        else { return nil }
        return URL(string: "view-source:" + pageURL)
    }

    public func resolve(_ raw: String) -> URL? {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }

        if let colon = input.firstIndex(of: ":"),
           Self.schemes.contains(input[..<colon].lowercased()),
           let url = URL(string: input) {
            let scheme = input[..<colon].lowercased()
            let needsHost = scheme == "http" || scheme == "https"
            if !needsHost || !(url.host ?? "").isEmpty { return url }
        }

        if !input.contains(where: \.isWhitespace) {
            let host = Self.host(of: input)
            if Self.isLocal(host), let url = URL(string: "http://" + input) { return url }
            if Self.isDomain(host), let url = URL(string: "https://" + input) { return url }
        }

        return searchEngine.searchURL(for: input)
    }

    /// "example.com:8080/path?x" → "example.com"
    private static func host(of input: String) -> String {
        let end = input.firstIndex(where: { "/?#".contains($0) }) ?? input.endIndex
        let hostAndPort = input[..<end]
        let host = hostAndPort.split(separator: ":", maxSplits: 1).first.map(String.init) ?? ""
        return host.lowercased()
    }

    private static func isLocal(_ host: String) -> Bool {
        host == "localhost" || isIPv4(host)
    }

    private static func isIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { part in
            guard let n = Int(part), part.allSatisfy(\.isNumber) else { return false }
            return (0...255).contains(n)
        }
    }

    private static func isDomain(_ host: String) -> Bool {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let tld = labels.last, tld.count >= 2, tld.allSatisfy(\.isLetter) else {
            return false
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        return labels.allSatisfy { label in
            !label.isEmpty && label.unicodeScalars.allSatisfy { allowed.contains($0) }
        }
    }
}
