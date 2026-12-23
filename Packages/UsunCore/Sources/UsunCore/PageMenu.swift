import Foundation

/// What was right-clicked in a page.
public struct PageMenuTarget: Equatable, Sendable {
    public enum Media: Sendable { case none, image, video, audio }

    public var pageURL: String
    /// The link's address, or "".
    public var linkURL: String
    /// The image's, video's or audio's address, or "".
    public var mediaURL: String
    public var media: Media
    public var selection: String

    public init(pageURL: String = "", linkURL: String = "", mediaURL: String = "", media: Media = .none, selection: String = "") {
        self.pageURL = pageURL
        self.linkURL = linkURL
        self.mediaURL = mediaURL
        self.media = media
        self.selection = selection
    }
}

public enum PageMenuAction: Equatable, Sendable {
    case openInNewTab(URL)
    case openInNewWindow(URL)
    case openInSplit(URL)
    case download(String)
    case copyText(String)
    case copyImage(String)
    /// A new tab that comes to the front (a search, or an address in the selection).
    case show(URL)
}

public struct PageMenuItem: Equatable, Sendable {
    public let title: String
    public let action: PageMenuAction
}

/// The page's right-click menu, as in Chrome: what Usun adds to Chromium's own items
/// (Copy, Back, Reload, View Page Source, spelling…).
public struct PageMenu: Equatable, Sendable {
    /// Above Chromium's items, a separator between groups: the link's, then the image's.
    public private(set) var groups: [[PageMenuItem]] = []
    /// After Copy: searching the web for the selection.
    public private(set) var search: PageMenuItem?

    /// `canSplit`: the tab can get another pane.
    public init(for target: PageMenuTarget, resolver: AddressResolver, canSplit: Bool) {
        if !target.linkURL.isEmpty { groups.append(Self.link(target, canSplit: canSplit)) }
        if target.media != .none, !target.mediaURL.isEmpty { groups.append(Self.media(target)) }
        search = Self.search(target.selection, resolver)
    }

    private static func link(_ target: PageMenuTarget, canSplit: Bool) -> [PageMenuItem] {
        let link = target.linkURL
        if link.lowercased().hasPrefix("mailto:") {
            let address = link.dropFirst("mailto:".count).prefix { $0 != "?" }
            return [PageMenuItem(title: "Copy Email Address", action: .copyText(address.removingPercentEncoding ?? String(address)))]
        }
        var items: [PageMenuItem] = []
        if let url = openable(link, from: target.pageURL) {
            items.append(PageMenuItem(title: "Open Link in New Tab", action: .openInNewTab(url)))
            items.append(PageMenuItem(title: "Open Link in New Window", action: .openInNewWindow(url)))
            if canSplit { items.append(PageMenuItem(title: "Open Link in Split View", action: .openInSplit(url))) }
            items.append(PageMenuItem(title: "Download Linked File", action: .download(link)))
        }
        items.append(PageMenuItem(title: "Copy Link Address", action: .copyText(link)))
        return items
    }

    private static func media(_ target: PageMenuTarget) -> [PageMenuItem] {
        let address = target.mediaURL
        let name = switch target.media {
        case .video: "Video"
        case .audio: "Audio"
        case .image, .none: "Image"
        }
        var items: [PageMenuItem] = []
        if let url = openable(address, from: target.pageURL) {
            items.append(PageMenuItem(title: "Open \(name) in New Tab", action: .openInNewTab(url)))
        }
        // A stream made by the page's script (blob:) has no file to get.
        if !address.lowercased().hasPrefix("blob:") {
            items.append(PageMenuItem(title: "Save \(name) to Downloads", action: .download(address)))
        }
        if target.media == .image {
            items.append(PageMenuItem(title: "Copy Image", action: .copyImage(address)))
        }
        items.append(PageMenuItem(title: "Copy \(name) Address", action: .copyText(address)))
        return items
    }

    /// Searches for the selected text, or goes to it when it is a web address.
    private static func search(_ selection: String, _ resolver: AddressResolver) -> PageMenuItem? {
        let text = selection.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty else { return nil }
        let shown = text.count > 30 ? text.prefix(29).trimmingCharacters(in: .whitespaces) + "…" : text
        if resolver.isAddress(text), let url = resolver.resolve(text), isWeb(url) {
            return PageMenuItem(title: "Go to \(shown)", action: .show(url))
        }
        // Chrome's limit is similar: a longer address is refused by the search engines.
        return PageMenuItem(title: "Search \(resolver.searchEngine.displayName) for “\(shown)”",
                            action: .show(resolver.searchEngine.searchURL(for: String(text.prefix(1000)))))
    }

    /// Web addresses, and files linked from a file; never a page's javascript: or data:.
    private static func openable(_ address: String, from page: String) -> URL? {
        guard let url = URL(string: address) else { return nil }
        if isWeb(url) { return url }
        return url.isFileURL && URL(string: page)?.isFileURL == true ? url : nil
    }

    private static func isWeb(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    }
}
