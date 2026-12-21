import Foundation

/// Why a page's process ended (CEF's cef_termination_status_t, in its order).
public enum PageCrashStatus: Int, Sendable {
    case abnormal = 0, killed, crashed, outOfMemory, launchFailed, integrityFailure, evictedForMemory

    public var description: String {
        switch self {
        case .abnormal: "ended abnormally"
        case .killed: "was ended"
        case .crashed: "crashed"
        case .outOfMemory: "ran out of memory"
        case .launchFailed: "could not start"
        case .integrityFailure: "failed an integrity check"
        case .evictedForMemory: "was unloaded to save memory"
        }
    }

    /// A real failure: worth logging and reporting. Ended on purpose (the Task Manager,
    /// the system reclaiming memory) is not.
    public var isCrash: Bool { self != .killed && self != .evictedForMemory }
}

/// One crash, as written to the crash log and to a pre-filled GitHub issue. Holds nothing
/// personal: a page crash keeps only the site's host, an app crash only image names and
/// symbols (no file paths).
public struct CrashReport: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case page(host: String?, status: PageCrashStatus, code: Int32)
        case app(exception: String?, frames: [String])
    }

    public var date: Date
    public var kind: Kind
    public var appVersion: String
    public var systemVersion: String
    public var architecture: String

    public init(date: Date, kind: Kind, appVersion: String, systemVersion: String, architecture: String) {
        self.date = date
        self.kind = kind
        self.appVersion = appVersion
        self.systemVersion = systemVersion
        self.architecture = architecture
    }

    /// Where crash reports are filed.
    public static let issuesURL = URL(string: "https://github.com/galto4ir/usun-browser/issues/new")!

    /// The frames an issue lists at most (GitHub links must stay short).
    static let maxFrames = 12

    /// A page's host, or nil (a blank page, an address without one).
    public static func host(of url: String) -> String? {
        guard let host = URLComponents(string: url)?.host, !host.isEmpty else { return nil }
        return host
    }

    /// One line for the crash log.
    public var logLine: String {
        let time = ISO8601DateFormatter().string(from: date)
        let what: String
        switch kind {
        case .page(let host, let status, let code):
            what = "page \(status.description) (code \(code))  \(host ?? "blank page")"
        case .app(let exception, let frames):
            what = "app crashed  \(exception ?? "unknown")" + (frames.first.map { "  at \($0)" } ?? "")
        }
        return "\(time)  \(what)  Usun \(appVersion) · \(systemVersion) · \(architecture)"
    }

    public var issueTitle: String {
        switch kind {
        case .page(let host, _, _): "Page crash on \(host ?? "a blank page")"
        case .app(let exception, _): "App crash: \(exception ?? "unknown")"
        }
    }

    public var issueBody: String {
        var lines = [
            "**What were you doing when it crashed?**",
            "",
            "<!-- A few words help a lot. -->",
            "",
            "---",
            "- Usun: \(appVersion)",
            "- System: \(systemVersion) (\(architecture))",
        ]
        switch kind {
        case .page(let host, let status, let code):
            lines.append("- Site: \(host ?? "blank page")")
            lines.append("- The page \(status.description) (code \(code))")
        case .app(let exception, let frames):
            lines.append("- Exception: \(exception ?? "unknown")")
            if !frames.isEmpty {
                lines += ["", "Crashed thread:", "```"] + frames.prefix(Self.maxFrames) + ["```"]
            }
        }
        return lines.joined(separator: "\n")
    }

    /// A new GitHub issue filled in with this report; the user reads and sends it.
    public var issueURL: URL {
        var parts = URLComponents(url: Self.issuesURL, resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "title", value: issueTitle), URLQueryItem(name: "body", value: issueBody)]
        return parts.url!
    }
}

/// macOS's crash report (.ips) of the app itself, in ~/Library/Logs/DiagnosticReports.
public struct AppCrashFile: Equatable, Sendable {
    public var appName: String
    /// "EXC_BAD_ACCESS (SIGSEGV)".
    public var exception: String?
    /// The crashed thread's frames: "image  symbol", or "image  +offset" without a symbol.
    public var frames: [String]

    /// Reads a .ips: a one-line JSON header, then the JSON report. nil if it isn't one.
    public static func parse(_ text: String) -> AppCrashFile? {
        let parts = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let header = try? JSONSerialization.jsonObject(with: Data(parts[0].utf8)) as? [String: Any],
              let appName = header["app_name"] as? String ?? header["name"] as? String,
              let body = try? JSONSerialization.jsonObject(with: Data(parts[1].utf8)) as? [String: Any]
        else { return nil }

        var exception: String?
        if let info = body["exception"] as? [String: Any], let type = info["type"] as? String {
            exception = (info["signal"] as? String).map { "\(type) (\($0))" } ?? type
        }
        let images = (body["usedImages"] as? [[String: Any]] ?? []).map { $0["name"] as? String ?? "?" }
        let threads = body["threads"] as? [[String: Any]] ?? []
        let crashed = threads.first { $0["triggered"] as? Bool == true }
        let frames = (crashed?["frames"] as? [[String: Any]] ?? []).map { frame -> String in
            let index = frame["imageIndex"] as? Int ?? -1
            let image = images.indices.contains(index) ? images[index] : "?"
            if let symbol = frame["symbol"] as? String { return "\(image)  \(symbol)" }
            return "\(image)  +\(frame["imageOffset"] as? Int ?? 0)"
        }
        return AppCrashFile(appName: appName, exception: exception, frames: frames)
    }

    /// The newest crash report of `appName` itself (not its helpers) changed after `date`.
    public static func newest(in folder: URL, appName: String, after date: Date) -> URL? {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        return files
            .filter { $0.pathExtension == "ips" && $0.lastPathComponent.hasPrefix("\(appName)-") }
            .compactMap { url -> (URL, Date)? in
                guard let modified = try? url.resourceValues(forKeys: Set(keys)).contentModificationDate,
                      modified > date else { return nil }
                return (url, modified)
            }
            .max { $0.1 < $1.1 }?.0
    }

    /// macOS's crash reports folder for this user.
    public static var reportsFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
    }
}

/// crashes.log in the data folder: one line per crash, the newest last.
public struct CrashLog: Sendable {
    public let url: URL
    public let keepLines: Int

    public init(url: URL, keepLines: Int = 500) {
        self.url = url
        self.keepLines = keepLines
    }

    public func append(_ report: CrashReport) throws {
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        var lines = old.split(separator: "\n").map(String.init)
        lines.append(report.logLine)
        let kept = lines.suffix(keepLines)
        try (kept.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}

/// A file that exists while the app runs: found at the next start, the last run never
/// quit (it crashed, was force quit or the Mac lost power).
public struct RunMarker: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// Marks this run as started. Returns when the previous run started if it never ended.
    @discardableResult
    public func begin(now: Date = Date()) -> Date? {
        let formatter = ISO8601DateFormatter()
        let previous = (try? String(contentsOf: url, encoding: .utf8))
            .flatMap { formatter.date(from: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        try? formatter.string(from: now).write(to: url, atomically: true, encoding: .utf8)
        return previous
    }

    /// Marks this run as ended cleanly.
    public func end() {
        try? FileManager.default.removeItem(at: url)
    }
}
