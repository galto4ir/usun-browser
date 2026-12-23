import Foundation

/// Links that belong to another app ("macappstore://…", "zoommtg://…", "mailto:…").
public enum ExternalLink {
    /// Never handed to macOS from a page, asked or not (Chrome's list, and AppleScript,
    /// Terminal's man pages and network shares).
    private static let refused: Set<String> = [
        "afp", "applescript", "cifs", "data", "disk", "disks", "file", "hcp", "ie.http", "javascript", "mk", "ms-help",
        "nfs", "nntp", "res", "shell", "smb", "vbscript", "view-source", "vnd.ms.radio", "x-man-page",
    ]

    /// What Usun loads itself.
    private static let own: Set<String> = [
        "http", "https", "about", "blob", "filesystem", "ws", "wss", "devtools", "chrome", "chrome-error",
        "chrome-extension", "chrome-search", "chrome-untrusted",
    ]

    public static func mayOpen(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        // One letter is a Windows drive; "local+…" is an app's own, not for pages (Chrome's rules).
        return scheme.count > 1 && !scheme.hasPrefix("local+") && !refused.contains(scheme) && !own.contains(scheme)
    }

    /// Whether "always allow" may be kept for a site: only over https or on this Mac, where
    /// nobody on the network can pretend to be it.
    public static func mayRemember(origin: String) -> Bool {
        guard let parts = URLComponents(string: origin), let host = parts.host?.lowercased() else { return false }
        return parts.scheme == "https" || host == "localhost" || host.hasSuffix(".localhost") || host == "127.0.0.1" || host == "[::1]"
    }

    /// An email link the user clicked opens the mail app at once, as in Chrome.
    public static func opensWithoutAsking(_ url: URL, userGesture: Bool) -> Bool {
        userGesture && url.scheme?.lowercased() == "mailto"
    }
}
