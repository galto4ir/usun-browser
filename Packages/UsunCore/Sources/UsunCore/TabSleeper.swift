import Foundation

/// Sleeping tabs (Memory Saver): a loaded Today tab not shown for `interval` lets its
/// page go, keeping its place, title and icon; selecting it loads the page again.
/// Pinned tabs (and folders) and Favorites stay as they are, the selected tab and tabs
/// in `keepAwake` (playing sound, DevTools open) stay awake, and a split sleeps only as a
/// whole: when all its tabs are idle and none is selected or kept awake.
public enum TabSleeper {
    public static let defaultInterval: TimeInterval = 30 * 60

    public static func idsToSleep(
        in list: TabList,
        selectedID: String?,
        loaded: Set<String>,
        keepAwake: Set<String>,
        now: Date,
        interval: TimeInterval = defaultInterval
    ) -> [String] {
        list.today.flatMap { row -> [String] in
            let tabs = row.splitID.map { list.tabs(inSplit: $0) } ?? [row]
            let idle = tabs.allSatisfy {
                $0.id != selectedID && !keepAwake.contains($0.id) && now.timeIntervalSince($0.lastActive) >= interval
            }
            return idle ? tabs.map(\.id).filter(loaded.contains) : []
        }
    }
}
