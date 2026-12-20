import Foundation

/// Automatic picture-in-picture: a video playing in a tab the user stops seeing goes to the
/// picture-in-picture window, and comes back when the tab is seen again. A window's tabs
/// are seen while the window is in front of the user (the app active, the window main and
/// not minimised) and they are shown in it (the selected tab, with its split's panes);
/// switching tab or Profile, switching app or minimising stops seeing them.
public struct AutoPictureInPicture: Equatable, Sendable {
    /// What changed between two looks at a window.
    public struct Change: Equatable, Sendable {
        /// Tabs no longer seen: their playing video goes to picture-in-picture.
        public var leaving: Set<String>
        /// Tabs seen again: their video comes back from picture-in-picture.
        public var returning: Set<String>
    }

    /// The tabs seen at the last look.
    public private(set) var seen: Set<String> = []

    public init() {}

    /// The tabs a window lets the user see: its shown tabs while it is in front, else none.
    public static func seenTabs(shown: Set<String>, windowInFront: Bool) -> Set<String> {
        windowInFront ? shown : []
    }

    /// Looks again: `now` is what the user sees. Turned off (`enabled` false), nothing
    /// leaves, but tabs seen again still come back (a video sent away before it was turned
    /// off returns as usual).
    public mutating func update(seeing now: Set<String>, enabled: Bool = true) -> Change {
        let change = Change(leaving: enabled ? seen.subtracting(now) : [], returning: now.subtracting(seen))
        seen = now
        return change
    }

    /// A tab's title for the picture-in-picture row, without a leading unread count: sites
    /// such as YouTube start it with "(39) " (notifications), which says nothing about the video.
    public static func videoTitle(_ title: String) -> String {
        guard let range = title.range(of: #"^\(\d+\+?\)\s+"#, options: .regularExpression) else { return title }
        return String(title[range.upperBound...])
    }

    /// Parses the saved setting: on unless it says "false".
    public static func isEnabled(_ saved: String?) -> Bool {
        saved != "false"
    }
}
