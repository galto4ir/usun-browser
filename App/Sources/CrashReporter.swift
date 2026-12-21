import AppKit
import UsunCore

/// Keeps the crash log (crashes.log in the data folder) and makes the reports the crash
/// screen and the launch after an app crash offer to send. Nothing leaves the Mac unless
/// the user sends the GitHub issue it opens. Main thread only.
final class CrashReporter {
    static let shared = CrashReporter()

    private var log: CrashLog?
    /// crashes.log (smoke tests read it).
    var logURL: URL? { log?.url }
    private var marker: RunMarker?

    /// Starts this run's marker. If the last run crashed (it never quit and macOS wrote a
    /// crash report since it started), logs that crash and returns its report.
    func start(paths: AppPaths) -> CrashReport? {
        log = CrashLog(url: paths.crashLog)
        let runMarker = RunMarker(url: paths.runMarker)
        marker = runMarker
        // Not quit: it crashed, or was force quit, or the Mac lost power. Only a crash
        // leaves a crash report.
        guard let lastStart = runMarker.begin(),
              let file = AppCrashFile.newest(in: AppCrashFile.reportsFolder,
                                             appName: Self.appName, after: lastStart),
              let text = try? String(contentsOf: file, encoding: .utf8),
              let parsed = AppCrashFile.parse(text)
        else { return nil }
        let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let crash = report(.app(exception: parsed.exception, frames: parsed.frames), date: modified ?? Date())
        write(crash)
        return crash
    }

    /// This run quit cleanly.
    func end() {
        marker?.end()
    }

    /// Logs a page's crash; returns its report, or nil if it was ended on purpose.
    func pageCrashed(url: String, status: Int32, code: Int32) -> CrashReport? {
        guard let status = PageCrashStatus(rawValue: Int(status)), status.isCrash else { return nil }
        let crash = report(.page(host: CrashReport.host(of: url), status: status, code: code))
        write(crash)
        return crash
    }

    /// Shows crashes.log in the Finder (or says there is none yet).
    func revealLog() {
        guard let url = log?.url, FileManager.default.fileExists(atPath: url.path) else {
            let alert = NSAlert()
            alert.messageText = "No crashes so far"
            alert.informativeText = "Crashes of Usun Browser and its pages are listed in crashes.log in its data folder."
            alert.runModal()
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Asks, after the app crashed last time, whether to report it. Returns the issue to
    /// open, or nil.
    func askToReport(_ crash: CrashReport) -> URL? {
        let alert = NSAlert()
        alert.messageText = "Usun Browser quit unexpectedly last time"
        alert.informativeText = "Sending a report helps get it fixed. It opens a GitHub issue with the app "
            + "and macOS versions and where it crashed; you see everything before you send it."
        alert.addButton(withTitle: "Report…")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn ? crash.issueURL : nil
    }

    private func write(_ crash: CrashReport) {
        do {
            try log?.append(crash)
        } catch {
            NSLog("Usun: could not write the crash log: %@", "\(error)")
        }
    }

    private func report(_ kind: CrashReport.Kind, date: Date = Date()) -> CrashReport {
        CrashReport(date: date, kind: kind, appVersion: Self.appVersion,
                    systemVersion: Self.systemVersion, architecture: Self.architecture)
    }

    /// The executable's name, which macOS's crash reports start with.
    private static var appName: String {
        Bundle.main.executableURL?.lastPathComponent ?? "Usun Browser"
    }

    private static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    private static var systemVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    private static var architecture: String {
        #if arch(arm64)
        "arm64"
        #else
        "x86_64"
        #endif
    }
}
