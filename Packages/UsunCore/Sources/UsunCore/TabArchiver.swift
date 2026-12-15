import Foundation

/// The Today-tab cleanup rule (spec §6.2): a Today tab that has not been shown for
/// `interval` is archived. Pinned tabs and the selected tab are never archived.
/// A split archives when all its tabs are idle and none is selected.
public enum TabArchiver {
    public static let defaultInterval: TimeInterval = 12 * 60 * 60

    public static func idsToArchive(
        in list: TabList,
        selectedID: String?,
        now: Date,
        interval: TimeInterval = defaultInterval
    ) -> [String] {
        list.today.flatMap { row -> [String] in
            let tabs = row.splitID.map { list.tabs(inSplit: $0) } ?? [row]
            let idle = tabs.allSatisfy { $0.id != selectedID && now.timeIntervalSince($0.lastActive) >= interval }
            return idle ? tabs.map(\.id) : []
        }
    }
}
