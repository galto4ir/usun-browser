import Foundation

/// Recently closed tabs for "Reopen Closed Tab" (⌘⇧T), newest last, at most `limit`.
public struct ClosedTabStack: Sendable {
    public let limit: Int
    public private(set) var tabs: [TabRecord] = []

    public init(limit: Int = 25) {
        precondition(limit >= 0, "limit must not be negative")
        self.limit = limit
    }

    public var isEmpty: Bool { tabs.isEmpty }

    /// Remembers a closed tab. Blank tabs are not worth reopening and are skipped.
    public mutating func push(_ tab: TabRecord) {
        guard !tab.url.isEmpty, tab.url != "about:blank" else { return }
        tabs.append(tab)
        if tabs.count > limit {
            tabs.removeFirst(tabs.count - limit)
        }
    }

    public mutating func pop() -> TabRecord? {
        tabs.popLast()
    }
}
