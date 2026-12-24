import Foundation

/// A browsing profile: its own isolated Chromium data folder `Profiles/<id>/`.
public struct ProfileRecord: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// An emoji, "symbol:<SF Symbol name>", or "" for the name's first letter (`ProfileIcon`).
    public var icon: String
    /// "#rrggbb".
    public var color: String
    public var position: Int
    /// The theme (`ProfileTheme`): the content over the colour, light or dark.
    public var appearance: ThemeAppearance
    /// How much of the colour shows, 0…1.
    public var intensity: Double
    /// How much grain, 0…1.
    public var grain: Double
    /// How much of the desktop shows through, blurred, 0…1.
    public var glass: Double

    public init(
        id: String, name: String, icon: String, color: String, position: Int,
        appearance: ThemeAppearance = ProfileTheme.newProfile.appearance,
        intensity: Double = ProfileTheme.newProfile.intensity,
        grain: Double = ProfileTheme.newProfile.grain,
        glass: Double = ProfileTheme.newProfile.glass
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.color = color
        self.position = position
        self.appearance = appearance
        self.intensity = intensity
        self.grain = grain
        self.glass = glass
    }

    /// The theme fields together.
    public var theme: ProfileTheme {
        get { ProfileTheme(appearance: appearance, intensity: intensity, grain: grain, glass: glass) }
        set {
            appearance = newValue.appearance
            intensity = newValue.intensity
            grain = newValue.grain
            glass = newValue.glass
        }
    }

    /// Created on first launch. Its id is "personal" so Plan 1's data folder
    /// (`Profiles/personal`, with the user's logins) keeps working.
    public static let firstProfile = ProfileRecord(
        id: "personal", name: "Personal", icon: "⚡", color: "#6366ff", position: 0,
        appearance: ProfileTheme.firstProfile.appearance,
        intensity: ProfileTheme.firstProfile.intensity,
        grain: ProfileTheme.firstProfile.grain,
        glass: ProfileTheme.firstProfile.glass
    )

    /// What incognito windows show instead of a Profile. Never saved: it only exists in
    /// `BrowserStore.incognito()`. Real ids are "personal" or start with "p-" (`newID`).
    public static let incognito = ProfileRecord(
        id: "incognito", name: "Incognito", icon: "symbol:eyeglasses", color: "#15151c", position: 0,
        appearance: .dark, intensity: 1, grain: 0, glass: 0
    )

    public static func isIncognito(_ profileID: String) -> Bool { profileID == incognito.id }
}

extension ProfileRecord {
    /// An id for a new profile: "p-" and 8 random hex digits. The prefix keeps it apart
    /// from Chromium's own folders in Profiles/ and marks the folder as ours (AppPaths).
    public static func newID() -> String {
        "p-" + String(UUID().uuidString.lowercased().prefix(8))
    }
}

/// Where a tab lives: the three sidebar sections (the favorites grid, Pinned and Today),
/// or the archive (Today tabs closed after 12 idle hours).
public enum TabSection: String, Sendable, CaseIterable {
    case favorite
    case pinned
    case today
    case archived
}

public struct TabRecord: Equatable, Sendable, Identifiable {
    public var id: String
    public var profileID: String
    public var section: TabSection
    /// Order within its section, 0-based. In Pinned, the order within its folder (or the
    /// top level), shared with the folders there.
    public var position: Int
    /// The Pinned folder the tab is in (`FolderRecord.id`), or nil at the top level. Only
    /// pinned tabs have one.
    public var folderID: String?
    /// The split the tab is shown in (`SplitRecord.id`), or nil. Never set for favorites
    /// or archived tabs.
    public var splitID: String?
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
        folderID: String? = nil,
        url: String,
        title: String = "",
        customTitle: String? = nil,
        lastActive: Date,
        created: Date,
        splitID: String? = nil
    ) {
        self.id = id
        self.profileID = profileID
        self.section = section
        self.position = position
        self.folderID = folderID
        self.splitID = splitID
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
        if let page = InternalPage(url: url) { return page.title }
        return url
    }
}

/// Two to four tabs of one profile shown together (spec 2026-12-15). Its tabs point at
/// it with `TabRecord.splitID`; `layout` places them.
public struct SplitRecord: Equatable, Sendable, Identifiable {
    public var id: String
    public var profileID: String
    public var layout: SplitLayout
    /// The pane that has the keyboard (shown selected in the sidebar).
    public var focusedTabID: String?

    public init(id: String = SplitRecord.newID(), profileID: String, layout: SplitLayout, focusedTabID: String? = nil) {
        self.id = id
        self.profileID = profileID
        self.layout = layout
        self.focusedTabID = focusedTabID
    }

    public static func newID() -> String { "s-" + UUID().uuidString.lowercased() }
}

/// Keys of the `settings` table.
public enum SettingKey {
    public static func selectedTab(profileID: String) -> String {
        "selectedTab.\(profileID)"
    }

    /// The profile the main window shows (restored at launch).
    public static let currentProfile = "currentProfile"

    /// The sidebar's width in points (`SidebarWidth`), the same in every window.
    public static let sidebarWidth = "sidebarWidth"

    /// The Library's width in points (`SidebarWidth.parseLibrary`), the same in every window.
    public static let libraryWidth = "library.width"

    /// The web search engine (`SearchEngine` raw value).
    public static let searchEngine = "searchEngine"

    /// Ad and tracker blocking on or off ("true"/"false"; on when missing).
    public static let contentBlockingEnabled = "contentBlocking.enabled"

    /// Looking for new versions of Usun on or off ("true"/"false"; on when missing).
    public static let checksForUpdates = "updates.check"
    /// The new version whose notice the user closed.
    public static let dismissedUpdate = "updates.dismissed"

    /// Automatic picture-in-picture on or off ("true"/"false"; on when missing).
    public static let autoPictureInPicture = "autoPictureInPicture.enabled"
    /// Sleeping tabs: seconds a tab may stay idle before it sleeps, or "never" (15 minutes when missing).
    public static let tabSleepInterval = "tabSleep.interval"
    /// Tabs the user keeps awake: a JSON array of tab ids.
    public static let keepAwakeTabs = "tabSleep.keepAwake"
    /// Sites where blocking is off: a JSON array of site keys (`ContentBlocking.siteKey`).
    public static let contentBlockingAllowedSites = "contentBlocking.allowedSites"

    /// Offer to save passwords after a login ("true"/"false"; on when missing).
    public static let offerToSavePasswords = "passwords.offerToSave"

    /// Ids of deleted profiles whose folders are still on disk (a JSON array), removed at
    /// the next launch. See `BrowserStore.deleteProfile` and `AppPaths.profileFoldersToRemove`.
    public static let pendingProfileDeletions = "pendingProfileDeletions"
}
