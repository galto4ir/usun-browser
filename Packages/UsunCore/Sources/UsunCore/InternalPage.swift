import Foundation

/// A page Usun draws itself over a tab. Its address is chrome://history, which the engine
/// has no page for and refuses (with no back/forward entry): the tab loads `engineURL`, an
/// empty about:blank#history (UBTab's EngineURL), and Usun draws over it. So it goes back
/// and forward, and comes back after a restart, like any page.
public enum InternalPage: String, Sendable, CaseIterable {
    case history

    /// The page at `url`: "chrome://history" (any case, with or without a trailing /) or
    /// the "about:blank#history" the tab loads for it.
    public init?(url: String) {
        let blank = "about:blank#"
        if url.hasPrefix(blank) {
            guard let page = InternalPage(rawValue: String(url.dropFirst(blank.count))) else { return nil }
            self = page
            return
        }
        guard let parts = URLComponents(string: url), parts.scheme?.lowercased() == "chrome",
              let host = parts.host?.lowercased(), parts.path.isEmpty || parts.path == "/",
              let page = InternalPage(rawValue: host) else { return nil }
        self = page
    }

    /// The address shown and typed.
    public var url: String { "chrome://\(rawValue)" }

    /// What the tab loads.
    public var engineURL: String { "about:blank#\(rawValue)" }

    public var title: String {
        switch self {
        case .history: "History"
        }
    }
}

/// History entries of one day, for the History page.
public struct HistoryDay: Equatable, Sendable, Identifiable {
    /// "Today", "Yesterday", "Saturday, 19 December" (with the year when not this year).
    public var title: String
    public var entries: [HistoryEntry]
    public var id: String { title }

    /// Groups entries (newest first) by the day of their last visit.
    public static func group(_ entries: [HistoryEntry], now: Date = Date(), calendar: Calendar = .current,
                             locale: Locale = .current) -> [HistoryDay] {
        let today = calendar.startOfDay(for: now)
        let thisYear = calendar.component(.year, from: now)
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        var days: [HistoryDay] = []
        var lastStart: Date?
        for entry in entries {
            let start = calendar.startOfDay(for: entry.lastVisit)
            if start == lastStart {
                days[days.count - 1].entries.append(entry)
                continue
            }
            lastStart = start
            let title: String
            if start == today {
                title = "Today"
            } else if calendar.date(byAdding: .day, value: 1, to: start) == today {
                title = "Yesterday"
            } else {
                let sameYear = calendar.component(.year, from: start) == thisYear
                formatter.setLocalizedDateFormatFromTemplate(sameYear ? "EEEEdMMMM" : "EEEEdMMMMyyyy")
                title = formatter.string(from: start)
            }
            days.append(HistoryDay(title: title, entries: [entry]))
        }
        return days
    }
}
