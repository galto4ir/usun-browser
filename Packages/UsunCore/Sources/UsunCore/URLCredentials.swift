import Foundation

/// Credentials typed or followed in a URL (`https://user:pass@host/`) are never stored:
/// the history and bookmarks keep the URL without them.
public enum URLCredentials {
    /// `url` without its user name and password; unchanged if it has none (or can't be parsed).
    public static func removed(from url: String) -> String {
        guard var components = URLComponents(string: url),
              components.user != nil || components.password != nil
        else { return url }
        components.user = nil
        components.password = nil
        return components.string ?? url
    }
}
