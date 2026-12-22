import Foundation

/// A tab read from another browser (an Arc Space's favorites, pinned and today tabs).
public struct ImportedTab: Equatable, Sendable {
    public var url: String
    /// The page's own title.
    public var title: String
    /// The name the user gave the tab, or nil.
    public var customTitle: String?
    public var isPinned: Bool
    /// When the tab was last used, if the browser says (the importer uses now otherwise).
    public var lastActive: Date?
    /// Arc's id for the sidebar item, as the file has it (its cached icon is named after
    /// it: `ArcSidebar.iconCacheName(forItemID:)`). Nil for other browsers.
    public var arcID: String?

    public init(
        url: String, title: String = "", customTitle: String? = nil, isPinned: Bool = false, lastActive: Date? = nil,
        arcID: String? = nil
    ) {
        self.url = url
        self.title = title
        self.customTitle = customTitle
        self.isPinned = isPinned
        self.lastActive = lastActive
        self.arcID = arcID
    }
}

/// One item of an imported Pinned section: a tab, or a folder with its children in order.
public indirect enum ImportedNode: Equatable, Sendable {
    case tab(ImportedTab)
    case folder(title: String, children: [ImportedNode])

    /// The tabs of `nodes`, depth-first.
    public static func tabs(in nodes: [ImportedNode]) -> [ImportedTab] {
        nodes.flatMap { node -> [ImportedTab] in
            switch node {
            case .tab(let tab): return [tab]
            case .folder(_, let children): return tabs(in: children)
            }
        }
    }
}

public struct ImportedBookmark: Equatable, Sendable {
    public var url: String
    public var title: String
    public var created: Date?

    public init(url: String, title: String = "", created: Date? = nil) {
        self.url = url
        self.title = title
        self.created = created
    }
}

/// One page of another browser's history.
public struct ImportedVisit: Equatable, Sendable {
    public var url: String
    public var title: String
    public var visitCount: Int
    public var lastVisit: Date

    public init(url: String, title: String = "", visitCount: Int = 1, lastVisit: Date) {
        self.url = url
        self.title = title
        self.visitCount = visitCount
        self.lastVisit = lastVisit
    }
}

/// A cookie's SameSite rule, with Chromium's own numbers (its `samesite` column).
public enum ImportedSameSite: Int, Sendable {
    case unspecified = -1
    case none = 0
    case lax = 1
    case strict = 2
}

/// A cookie with its value already decrypted. It lives in memory only: never log it and
/// never write it anywhere but into the target Profile through the engine.
public struct ImportedCookie: Equatable, Sendable {
    /// Chromium's `host_key`: starts with "." for a domain cookie, else the exact host.
    public var host: String
    public var name: String
    public var value: String
    public var path: String
    /// Nil for a session cookie.
    public var expires: Date?
    public var isSecure: Bool
    public var isHTTPOnly: Bool
    public var sameSite: ImportedSameSite

    public init(
        host: String, name: String, value: String, path: String = "/", expires: Date? = nil,
        isSecure: Bool = false, isHTTPOnly: Bool = false, sameSite: ImportedSameSite = .unspecified
    ) {
        self.host = host
        self.name = name
        self.value = value
        self.path = path
        self.expires = expires
        self.isSecure = isSecure
        self.isHTTPOnly = isHTTPOnly
        self.sameSite = sameSite
    }
}

/// A login read from another browser, its password already decrypted. It lives in memory
/// only: never log it and never write it anywhere but into `PasswordStore`.
public struct ImportedLogin: Equatable, Sendable {
    public var origin: String
    public var username: String
    public var password: String
    public var created: Date?
    public var lastUsed: Date?

    public init(origin: String, username: String, password: String, created: Date? = nil, lastUsed: Date? = nil) {
        self.origin = origin
        self.username = username
        self.password = password
        self.created = created
        self.lastUsed = lastUsed
    }
}

/// One Profile to create: an Arc Space or a Chromium browser profile.
public struct ImportedProfile: Equatable, Sendable {
    public var name: String
    /// The icon as `ProfileIcon.stored` has it (an emoji, or "symbol:<name>"), or nil for
    /// the next palette icon.
    public var icon: String?
    /// "#rrggbb", or nil for the next palette color.
    public var color: String?
    /// Light or dark content, intensity and grain; nil for `ProfileTheme.newProfile`.
    public var theme: ProfileTheme?
    /// The favorites grid, in order.
    public var favorites: [ImportedTab]
    /// Pinned: tabs and (nested) folders, in order.
    public var pinned: [ImportedNode]
    /// Today, in order.
    public var today: [ImportedTab]
    public var bookmarks: [ImportedBookmark]
    public var history: [ImportedVisit]
    public var cookies: [ImportedCookie]
    /// How many saved passwords the browser profile has (`PasswordStore.add` imports them).
    public var savedPasswordCount: Int

    public init(
        name: String, icon: String? = nil, color: String? = nil, theme: ProfileTheme? = nil,
        favorites: [ImportedTab] = [], pinned: [ImportedNode] = [], today: [ImportedTab] = [],
        bookmarks: [ImportedBookmark] = [], history: [ImportedVisit] = [], cookies: [ImportedCookie] = [],
        savedPasswordCount: Int = 0
    ) {
        self.name = name
        self.icon = icon
        self.color = color
        self.theme = theme
        self.favorites = favorites
        self.pinned = pinned
        self.today = today
        self.bookmarks = bookmarks
        self.history = history
        self.cookies = cookies
        self.savedPasswordCount = savedPasswordCount
    }

    /// Every tab: favorites, Pinned depth-first, then Today.
    public var allTabs: [ImportedTab] { favorites + ImportedNode.tabs(in: pinned) + today }
}

/// What an import did: one entry per `ImportedProfile`, in the same order.
public struct ImportSummary: Equatable, Sendable {
    public struct Profile: Equatable, Sendable {
        /// The new Profile's id. Empty if the Profile could not be created (see `problems`).
        public var profileID: String
        public var name: String
        public var tabs: Int
        public var bookmarks: Int
        public var history: Int
        /// Cookies read from the browser. The app writes them and says how many were set.
        public var cookiesFound: Int
        /// How many of them the app has set in the new Profile (the importer leaves 0).
        public var cookiesImported: Int
        /// Saved passwords found in the browser profile.
        public var savedPasswords: Int
        /// How many of them the app has saved in the new Profile (the importer leaves 0).
        public var passwordsImported: Int = 0
        /// What went wrong, in words for the user: "Bookmarks could not be imported: …".
        public var problems: [String]

        public init(
            profileID: String, name: String, tabs: Int = 0, bookmarks: Int = 0, history: Int = 0,
            cookiesFound: Int = 0, cookiesImported: Int = 0, savedPasswords: Int = 0, problems: [String] = []
        ) {
            self.profileID = profileID
            self.name = name
            self.tabs = tabs
            self.bookmarks = bookmarks
            self.history = history
            self.cookiesFound = cookiesFound
            self.cookiesImported = cookiesImported
            self.savedPasswords = savedPasswords
            self.problems = problems
        }
    }

    public var profiles: [Profile]
    /// The user stopped the import: what is in `profiles` was imported, the rest was not.
    public var stopped: Bool

    public init(profiles: [Profile] = [], stopped: Bool = false) {
        self.profiles = profiles
        self.stopped = stopped
    }
}
