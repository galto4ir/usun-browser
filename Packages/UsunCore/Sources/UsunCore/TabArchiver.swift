import Foundation

/// The Today-tab cleanup rule (spec §6.2): a Today tab that has not been shown for
/// `interval` is archived. Pinned tabs and the selected tab are never archived.
public enum TabArchiver {
    public static let defaultInterval: TimeInterval = 12 * 60 * 60

    public static func idsToArchive(
        in list: TabList,
        selectedID: String?,
        now: Date,
        interval: TimeInterval = defaultInterval
    ) -> [String] {
        list.today
            .filter { $0.id != selectedID && now.timeIntervalSince($0.lastActive) >= interval }
            .map(\.id)
    }
}
