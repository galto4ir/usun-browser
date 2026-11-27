import Foundation

/// A browsing profile: its own isolated Chromium data folder `Profiles/<id>/`.
public struct ProfileRecord: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// One emoji, as in Usun Terminal.
    public var icon: String
    /// "#rrggbb".
    public var color: String
    public var position: Int

    public init(id: String, name: String, icon: String, color: String, position: Int) {
        self.id = id
        self.name = name
        self.icon = icon
        self.color = color
        self.position = position
    }

    /// Created on first launch. Its id is "personal" so Plan 1's data folder
    /// (`Profiles/personal`, with the user's logins) keeps working.
    public static let firstProfile = ProfileRecord(
        id: "personal", name: "Personal", icon: "⚡", color: "#00c2ff", position: 0
    )
}

extension ProfileRecord {
    /// An id for a new profile: "p-" and 8 random hex digits. The prefix keeps it apart
    /// from Chromium's own folders in Profiles/ and marks the folder as ours (AppPaths).
    public static func newID() -> String {
        "p-" + String(UUID().uuidString.lowercased().prefix(8))
    }
}

/// Where a tab lives: the two sidebar sections, or the archive (closed after 12 idle hours).
public enum TabSection: String, Sendable, CaseIterable {
    case pinned
    case today
    case archived
}

public struct TabRecord: Equatable, Sendable, Identifiable {
    public var id: String
    public var profileID: String
    public var section: TabSection
    /// Order within its section, 0-based.
    public var position: Int
    public var url: String
    /// The page's own title (kept so restored tabs show it before they load).
    public var title: String
    /// A name the user gave the tab (double-click to rename), or nil.
    public var customTitle: String?
    /// When the tab was last shown; Today tabs are archived 12 hours after this.
    public var lastActive: Date
    public var created: Date

    public init(
        id: String = TabRecord.newID(),
        profileID: String,
        section: TabSection = .today,
        position: Int = 0,
        url: String,
        title: String = "",
        customTitle: String? = nil,
        lastActive: Date,
        created: Date
    ) {
        self.id = id
        self.profileID = profileID
        self.section = section
        self.position = position
        self.url = url
        self.title = title
        self.customTitle = customTitle
        self.lastActive = lastActive
        self.created = created
    }

    public static func newID() -> String {
        UUID().uuidString.lowercased()
    }

    /// What the sidebar shows: the user's name, else the page title, else the URL.
    public var displayTitle: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        if !title.isEmpty { return title }
        if url.isEmpty || url == "about:blank" { return "New Tab" }
        return url
    }
}

/// Keys of the `settings` table.
public enum SettingKey {
    public static func selectedTab(profileID: String) -> String {
        "selectedTab.\(profileID)"
    }

    /// The profile the main window shows (restored at launch).
    public static let currentProfile = "currentProfile"

    /// The web search engine (`SearchEngine` raw value).
    public static let searchEngine = "searchEngine"

    /// Ad and tracker blocking on or off ("true"/"false"; on when missing).
    public static let contentBlockingEnabled = "contentBlocking.enabled"
    /// Sites where blocking is off: a JSON array of site keys (`ContentBlocking.siteKey`).
    public static let contentBlockingAllowedSites = "contentBlocking.allowedSites"

    /// Ids of deleted profiles whose folders are still on disk (a JSON array), removed at
    /// the next launch. See `BrowserStore.deleteProfile` and `AppPaths.profileFoldersToRemove`.
    public static let pendingProfileDeletions = "pendingProfileDeletions"
}
