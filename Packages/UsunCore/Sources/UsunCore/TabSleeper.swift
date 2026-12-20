import Foundation

/// Sleeping tabs (Memory Saver): a loaded tab not shown for `interval` lets its page go,
/// keeping its place, title and icon; selecting it loads the page again. Every section
/// sleeps: Favorites, Pinned (in folders too) and Today. The selected tab and tabs in
/// `keepAwake` (playing sound, DevTools or picture-in-picture, the user's Keep Awake) stay
/// awake, and a split sleeps only as a whole: when all its tabs are idle and none is
/// selected or kept awake. A profile the window doesn't show passes no selected tab: its
/// selected tab sleeps too once idle (counted from when the profile was left).
public enum TabSleeper {
    public static let defaultInterval: TimeInterval = 15 * 60
    /// The choices of the "Sleep Tabs After" menu, in seconds; nil is Never.
    public static let intervalChoices: [TimeInterval?] = [5 * 60, 15 * 60, 30 * 60, 60 * 60, 2 * 60 * 60, nil]
    /// Memory pressure (macOS warns): tabs idle this long sleep at once.
    public static let pressureInterval: TimeInterval = 5 * 60

    /// "15 minutes", "1 hour", "Never".
    public static func title(of interval: TimeInterval?) -> String {
        guard let interval else { return "Never" }
        let minutes = Int(interval / 60)
        if minutes % 60 == 0 {
            let hours = minutes / 60
            return hours == 1 ? "1 hour" : "\(hours) hours"
        }
        return "\(minutes) minutes"
    }

    /// The setting's stored text ("900", "never") as an interval; the default when missing.
    public static func interval(fromSetting value: String?) -> TimeInterval? {
        guard let value else { return defaultInterval }
        if value == "never" { return nil }
        guard let seconds = TimeInterval(value), seconds > 0 else { return defaultInterval }
        return seconds
    }

    public static func setting(for interval: TimeInterval?) -> String {
        interval.map { String(Int($0)) } ?? "never"
    }

    public static func idsToSleep(
        in list: TabList,
        selectedID: String?,
        loaded: Set<String>,
        keepAwake: Set<String>,
        now: Date,
        interval: TimeInterval = defaultInterval
    ) -> [String] {
        var seenSplits: Set<String> = []
        return list.slots.flatMap { row -> [String] in
            if let splitID = row.splitID {
                guard seenSplits.insert(splitID).inserted else { return [] }
            }
            let tabs = row.splitID.map { list.tabs(inSplit: $0) } ?? [row]
            let idle = tabs.allSatisfy {
                $0.id != selectedID && !keepAwake.contains($0.id) && now.timeIntervalSince($0.lastActive) >= interval
            }
            return idle ? tabs.map(\.id).filter(loaded.contains) : []
        }
    }
}
