import Foundation

/// The Library's rules for downloads, without AppKit: where a new download is saved, how
/// files are grouped and filtered, and how their lines read.
public enum DownloadsLibrary {

    // MARK: Saving

    /// `folder/name`, or `name (1).ext`, `name (2).ext`… when that path is taken: `exists`
    /// says whether one is (a file on disk, or a download in progress that will become one).
    /// A name made only of an extension (".zshrc") or with none keeps its whole name as the base.
    public static func uniqueURL(in folder: URL, suggestedName: String, exists: (URL) -> Bool) -> URL {
        let name = sanitized(suggestedName)
        let first = folder.appendingPathComponent(name)
        guard exists(first) else { return first }
        let (base, ext) = split(name)
        var number = 1
        while true {
            let candidate = folder.appendingPathComponent("\(base) (\(number))\(ext)")
            if !exists(candidate) { return candidate }
            number += 1
        }
    }

    /// A file name that stays in its folder: no "/" or ":", no leading dots that hide it.
    static func sanitized(_ name: String) -> String {
        var clean = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        clean = clean.trimmingCharacters(in: .whitespacesAndNewlines)
        while clean.hasPrefix(".") { clean.removeFirst() }
        return clean.isEmpty ? "download" : clean
    }

    /// ("archive.tar", ".gz") for "archive.tar.gz"; the extension keeps its dot.
    static func split(_ name: String) -> (base: String, ext: String) {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return (name, "") }
        return (String(name[..<dot]), String(name[dot...]))
    }

    // MARK: Kinds

    public enum Kind: String, CaseIterable, Sendable {
        case all, images, videos, documents, archives

        public var title: String {
            switch self {
            case .all: "All"
            case .images: "Images"
            case .videos: "Videos"
            case .documents: "Documents"
            case .archives: "Archives"
            }
        }
    }

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp", "svg", "avif", "ico"]
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "webm", "mkv", "avi"]
    static let archiveExtensions: Set<String> = ["zip", "gz", "tgz", "bz2", "xz", "7z", "rar", "tar", "dmg", "pkg", "iso"]
    static let documentExtensions: Set<String> = ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "key", "pages", "numbers",
                                                  "txt", "md", "rtf", "csv", "json", "html", "htm", "xml", "epub"]

    /// Whether a file with this name belongs in `kind`.
    public static func matches(_ name: String, kind: Kind) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        switch kind {
        case .all: return true
        case .images: return imageExtensions.contains(ext)
        case .videos: return videoExtensions.contains(ext)
        case .archives: return archiveExtensions.contains(ext)
        case .documents: return documentExtensions.contains(ext)
        }
    }

    /// Images and videos: what the Media grid shows.
    public static func isMedia(_ name: String) -> Bool {
        matches(name, kind: .images) || matches(name, kind: .videos)
    }

    // MARK: Files

    /// A file or folder in the downloads folder.
    public struct File: Equatable, Sendable, Identifiable {
        public let url: URL
        public let date: Date
        public let isFolder: Bool
        /// The page the file was downloaded from (Finder's "Where from"), if known.
        public let source: URL?

        public init(url: URL, date: Date, isFolder: Bool, source: URL?) {
            self.url = url
            self.date = date
            self.isFolder = isFolder
            self.source = source
        }

        public var id: URL { url }
        public var name: String { url.lastPathComponent }
    }

    /// `files` of `kind` whose name contains `query` (case and accents ignored), newest first.
    public static func filter(_ files: [File], kind: Kind, query: String) -> [File] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        return files
            .filter { kind == .all || (!$0.isFolder && matches($0.name, kind: kind)) }
            .filter { needle.isEmpty || $0.name.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            .sorted { $0.date > $1.date }
    }

    // MARK: Sections

    public struct Section: Equatable, Sendable, Identifiable {
        public let title: String
        public let files: [File]
        public var id: String { title }
    }

    /// Files (already sorted newest first) grouped by day: "Today", "Yesterday", "N days ago"
    /// within a week, then one section per month ("November 2026").
    /// The newest `limit` files (the Library button's hover list, as in Arc).
    public static func recent(_ files: [File], limit: Int) -> [File] {
        Array(files.sorted { $0.date > $1.date }.prefix(max(0, limit)))
    }

    /// "Just now", "5 minutes ago", "3 hours ago", "Yesterday", "2 days ago",
    /// "1 week ago", "3 weeks ago", then the month ("November 2026").
    public static func ago(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "Just now" }
        if seconds < 3600 {
            let minutes = Int(seconds / 60)
            return minutes == 1 ? "1 minute ago" : "\(minutes) minutes ago"
        }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 {
            let hours = Int(seconds / 3600)
            return hours == 1 ? "1 hour ago" : "\(hours) hours ago"
        }
        if days == 1 { return "Yesterday" }
        if days < 7 { return "\(days) days ago" }
        if days < 28 {
            let weeks = days / 7
            return weeks == 1 ? "1 week ago" : "\(weeks) weeks ago"
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "LLLL yyyy"
        return formatter.string(from: date)
    }

    public static func sections(_ files: [File], now: Date, calendar: Calendar = .current) -> [Section] {
        var result: [Section] = []
        for file in files {
            let title = sectionTitle(for: file.date, now: now, calendar: calendar)
            if let last = result.last, last.title == title {
                result[result.count - 1] = Section(title: title, files: last.files + [file])
            } else {
                result.append(Section(title: title, files: [file]))
            }
        }
        return result
    }

    static func sectionTitle(for date: Date, now: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return "Today"
        case 1: return "Yesterday"
        case 2...6: return "\(days) days ago"
        default:
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "LLLL yyyy"
            return formatter.string(from: date)
        }
    }

    // MARK: Lines

    /// The line under a file's name: "Zip Archive from googleusercontent.com", or just the
    /// kind when the source is unknown. `kind` is the system's description ("PDF document").
    public static func subtitle(kind: String, source: URL?) -> String {
        guard let host = source?.host, !host.isEmpty else { return kind }
        let shortHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return "\(kind) from \(shortHost)"
    }

    /// "42% · 18.3 of 43.6 MB · 2.1 MB/s", "18.3 MB · 2.1 MB/s" without a total, "Paused · 42%".
    public static func progressText(received: Int64, total: Int64, speed: Int64, paused: Bool) -> String {
        var parts: [String] = []
        if total > 0 {
            let percent = Int((Double(received) / Double(total) * 100).rounded(.down))
            parts.append("\(min(percent, 100))%")
            parts.append("\(size(received, unitOf: total, withUnit: false)) of \(size(total))")
        } else {
            parts.append(size(received))
        }
        if paused {
            parts.insert("Paused", at: 0)
        } else if speed > 0 {
            parts.append("\(size(speed))/s")
        }
        return parts.joined(separator: " · ")
    }

    /// Bytes as Finder writes them (1000-based): "820 KB", "18.3 MB", "1.2 GB".
    public static func size(_ bytes: Int64) -> String {
        size(bytes, unitOf: bytes, withUnit: true)
    }

    private static func size(_ bytes: Int64, unitOf reference: Int64, withUnit: Bool) -> String {
        let units: [(String, Double)] = [("GB", 1e9), ("MB", 1e6), ("KB", 1e3)]
        let value = Double(bytes)
        for (unit, scale) in units where Double(reference) >= scale {
            let scaled = value / scale
            var number = scaled >= 100 || (unit == "KB" && scaled >= 10)
                ? String(Int(scaled.rounded())) : String(format: "%.1f", scaled)
            if number.hasSuffix(".0") { number.removeLast(2) }
            return withUnit ? "\(number) \(unit)" : number
        }
        return withUnit ? "\(bytes) bytes" : "\(bytes)"
    }
}
