import Foundation

/// Turns what the user typed in the command bar into a URL to load. In order:
/// - `view-source:` + an address → the source of that address (web and file pages only);
/// - a known scheme typed in full (http, https, file, about, data, mailto, chrome) → as is;
/// - another app's link with `://` (`ExternalLink`: "zoommtg://…") → as is;
/// - `/an/absolute/path` → a file URL;
/// - `[IPv6]`, localhost, IPv4 or `name:port` → http://;
/// - `host.tld` with a real top-level domain (`TopLevelDomains`) → https://; spaces after
///   the host are part of the path;
/// - `user:pass@` before either of those → the same, with the credentials (never a search:
///   it would send the password to the search engine);
/// - anything else → a web search with `searchEngine`.
public struct AddressResolver: Sendable {
    public var searchEngine: SearchEngine

    private static let schemes: Set<String> = ["http", "https", "file", "about", "data", "mailto", "chrome"]
    private static let viewSourcePrefix = "view-source:"

    public init(searchEngine: SearchEngine = .default) {
        self.searchEngine = searchEngine
    }

    /// View Source for the page at `pageURL`: `view-source:` + the URL, for web and file
    /// pages only (nil for a blank page, a source view, data: and other schemes).
    public static func viewSourceURL(for pageURL: String) -> URL? {
        guard let scheme = URL(string: pageURL)?.scheme?.lowercased(),
              ["http", "https", "file"].contains(scheme)
        else { return nil }
        return URL(string: viewSourcePrefix + pageURL)
    }

    public func resolve(_ raw: String) -> URL? {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }
        if let url = Self.address(input) { return url }
        // "user:password@something" that isn't a valid address: never send it to a search
        // engine, where the password would leave the Mac.
        return Self.looksLikeCredentials(input) ? nil : searchEngine.searchURL(for: input)
    }

    /// Input whose host part (after any "scheme://", before the first "/") starts with
    /// "name:secret@" (no spaces in name:secret).
    static func looksLikeCredentials(_ input: String) -> Bool {
        let afterScheme = input.range(of: "://").map { input[$0.upperBound...] } ?? input[...]
        let head = afterScheme.prefix { $0 != "/" }
        guard let at = head.lastIndex(of: "@") else { return false }
        let userinfo = head[..<at]
        guard !userinfo.contains(where: \.isWhitespace) else { return false }
        guard let colon = userinfo.firstIndex(of: ":") else { return false }
        return colon != userinfo.startIndex
    }

    /// True when `raw` loads as an address rather than a web search.
    public func isAddress(_ raw: String) -> Bool {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return !input.isEmpty && Self.address(input) != nil
    }

    /// `input` (trimmed, not empty) as an address, or nil if it is a search.
    static func address(_ input: String) -> URL? {
        if input.lowercased().hasPrefix(viewSourcePrefix) {
            let inner = String(input.dropFirst(viewSourcePrefix.count))
            guard let url = address(inner), let scheme = url.scheme?.lowercased(),
                  ["http", "https", "file"].contains(scheme)
            else { return nil }
            return URL(string: viewSourcePrefix + url.absoluteString)
        }
        if let url = withKnownScheme(input) { return url }
        if let separator = input.range(of: "://"), separator.upperBound != input.endIndex,
           !input.contains(where: \.isWhitespace), let url = URL(string: input), ExternalLink.mayOpen(url) {
            return url
        }
        if input.hasPrefix("/"), !input.hasPrefix("//") {
            return URL(fileURLWithPath: input)
        }
        return withoutScheme(input)
    }

    /// "https://example.com/a", "about:blank", "mailto:a@b.c". A scheme that needs more
    /// (a host, an @) and hasn't got it is not an address, and neither is a scheme followed
    /// by a space ("data: science jobs") or a web host with a space ("http://foo bar").
    private static func withKnownScheme(_ input: String) -> URL? {
        guard let colon = input.firstIndex(of: ":") else { return nil }
        let scheme = input[..<colon].lowercased()
        let afterColon = input[input.index(after: colon)...]
        guard schemes.contains(scheme), !(afterColon.first?.isWhitespace ?? false) else { return nil }
        if scheme == "http" || scheme == "https" {
            let authority = afterColon.drop(while: { $0 == "/" }).prefix(while: { !"/?#".contains($0) })
            guard !authority.contains(where: \.isWhitespace) else { return nil }
        }
        guard let url = URL(string: input.replacingOccurrences(of: " ", with: "%20")) else { return nil }
        switch scheme {
        case "http", "https": return (url.host ?? "").isEmpty ? nil : url
        case "mailto": return input.contains("@") ? url : nil
        // chrome://version, chrome://history (Usun's own page): needs a page name.
        case "chrome": return (url.host ?? "").isEmpty ? nil : url
        default: return url
        }
    }

    /// "example.com/a b", "localhost:3000", "[::1]:8080", "intranet:8080/wiki",
    /// "user:pass@example.com" (credentials are never sent to the search engine; a bare
    /// "user@example.com" is an email address, a search).
    private static func withoutScheme(_ input: String) -> URL? {
        let end = input.firstIndex(where: { "/?#".contains($0) }) ?? input.endIndex
        var hostAndPort = String(input[..<end])
        guard !hostAndPort.isEmpty, !hostAndPort.contains(where: \.isWhitespace) else { return nil }
        var userInfo = ""
        if let at = hostAndPort.lastIndex(of: "@") {
            guard hostAndPort[..<at].contains(":") else { return nil }
            userInfo = String(hostAndPort[...at])
            hostAndPort = String(hostAndPort[hostAndPort.index(after: at)...])
        }
        let rest = String(input[end...]).replacingOccurrences(of: " ", with: "%20")
        guard !rest.contains(where: \.isWhitespace), let (host, port) = split(hostAndPort) else { return nil }
        // An "@" inside the password is escaped: only the last one ends the credentials.
        let credentials = userInfo.isEmpty ? "" : userInfo.dropLast().replacingOccurrences(of: "@", with: "%40") + "@"
        let typed = credentials + hostAndPort + rest
        if isIPv6(host) || host.lowercased() == "localhost" || isIPv4(host) || (port != nil && isLabel(host)) {
            return URL(string: "http://" + typed)
        }
        if isDomain(host) {
            return URL(string: "https://" + typed)
        }
        return nil
    }

    /// "example.com:8080" → ("example.com", "8080"); "[::1]:80" → ("[::1]", "80").
    /// nil when there is a port that isn't a number from 1 to 65535.
    private static func split(_ hostAndPort: String) -> (host: String, port: String?)? {
        var host = hostAndPort
        var port: String?
        if hostAndPort.hasPrefix("["), let close = hostAndPort.firstIndex(of: "]") {
            host = String(hostAndPort[...close])
            let after = hostAndPort[hostAndPort.index(after: close)...]
            if !after.isEmpty {
                guard after.hasPrefix(":") else { return nil }
                port = String(after.dropFirst())
            }
        } else if let colon = hostAndPort.firstIndex(of: ":") {
            host = String(hostAndPort[..<colon])
            port = String(hostAndPort[hostAndPort.index(after: colon)...])
        }
        if let port {
            guard !port.isEmpty, port.count <= 5, port.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let number = Int(port), (1...65535).contains(number)
            else { return nil }
        }
        return host.isEmpty ? nil : (host, port)
    }

    private static func isIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { part in
            guard let n = Int(part), part.allSatisfy(\.isNumber) else { return false }
            return (0...255).contains(n)
        }
    }

    /// "[::1]", "[2001:db8::1]".
    private static func isIPv6(_ host: String) -> Bool {
        guard host.hasPrefix("["), host.hasSuffix("]"), host.count > 2 else { return false }
        var address = in6_addr()
        return String(host.dropFirst().dropLast()).withCString { inet_pton(AF_INET6, $0, &address) } == 1
    }

    /// Labels and a real top-level domain. Unicode hosts are checked in their ASCII
    /// (punycode) form: "münchen.de" → "xn--mnchen-3ya.de".
    private static func isDomain(_ host: String) -> Bool {
        guard let ascii = URL(string: "http://" + host)?.host?.lowercased() else { return false }
        var labels = ascii.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if labels.last == "" { labels.removeLast() }  // "example.com." (fully qualified)
        guard labels.count >= 2, let tld = labels.last, TopLevelDomains.contains(tld) else { return false }
        return labels.allSatisfy { isLabel($0, needsLetter: false) }
    }

    /// One DNS label: ASCII letters, digits and inner hyphens (with a letter, for a bare
    /// name like "intranet").
    private static func isLabel(_ label: String, needsLetter: Bool = true) -> Bool {
        guard !label.isEmpty, label.count <= 63, !label.hasPrefix("-"), !label.hasSuffix("-"),
              label.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-") })
        else { return false }
        return !needsLetter || label.contains(where: \.isLetter)
    }
}
