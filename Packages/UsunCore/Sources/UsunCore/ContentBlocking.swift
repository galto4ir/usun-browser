import Foundation

/// Ad and tracker blocking settings: on or off for the whole app, and the sites where it
/// is off. Read from and written to the settings table (`settings`), like DevToolsLayout.
public struct ContentBlocking: Equatable, Sendable {
    public var isEnabled: Bool
    public private(set) var allowedSites: [String]

    /// Reads the saved settings; anything missing or unreadable falls back to the
    /// default (blocking on, no allowed sites).
    public init(settings: (String) -> String?) {
        isEnabled = settings(SettingKey.contentBlockingEnabled) != "false"
        allowedSites = settings(SettingKey.contentBlockingAllowedSites)
            .flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
    }

    public func isAllowed(site: String) -> Bool {
        allowedSites.contains(site)
    }

    /// Turns blocking off (`allowed` true) or back on for `site`.
    public mutating func setAllowed(_ allowed: Bool, site: String) {
        allowedSites.removeAll { $0 == site }
        if allowed { allowedSites.append(site) }
        allowedSites.sort()
    }

    /// The settings to save.
    public var settings: [String: String] {
        let sites = (try? JSONEncoder().encode(allowedSites)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        return [
            SettingKey.contentBlockingEnabled: isEnabled ? "true" : "false",
            SettingKey.contentBlockingAllowedSites: sites,
        ]
    }

    /// The site a page belongs to, for "Allow Ads on <site>": its host, lowercased,
    /// without a leading "www.". Nil for pages without a host (file:, about:, data:).
    /// The engine (UBBlocker) derives the same key from the top page's URL.
    public static func siteKey(forURL url: String) -> String? {
        guard let host = URLComponents(string: url)?.host?.lowercased(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The hosts in a bundled blocklist file: one per line; blank lines and lines
    /// starting with "#" are skipped; lowercased and trimmed.
    public static func hosts(fromBlocklist text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }
}
