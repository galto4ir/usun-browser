import Foundation

/// When Usun asks to be the Mac's default browser: from its second launch on (an install that
/// existed before this question has been launched already), and once more two weeks after the
/// first time. Never a third time: Settings › General has the button.
public enum DefaultBrowserPrompt {
    static let launchesKey = "defaultBrowser.launches"
    static let timesAskedKey = "defaultBrowser.timesAsked"
    static let lastAskedKey = "defaultBrowser.lastAsked"
    static let mostTimes = 2
    static let pause: TimeInterval = 14 * 24 * 3600

    /// At launch, after the store is open. `isNewInstall`: the database file did not exist.
    public static func launched(store: BrowserStore, isNewInstall: Bool) throws {
        let before = isNewInstall ? 0 : max(1, number(launchesKey, in: store))
        try store.setSetting(launchesKey, to: String(min(before + 1, 2)))
    }

    /// Whether to ask now (if Usun isn't the default already).
    public static func isDue(in store: BrowserStore, now: Date = Date()) -> Bool {
        guard number(launchesKey, in: store) >= 2, !WelcomeState.isPending(in: store) else { return false }
        let times = number(timesAskedKey, in: store)
        guard times > 0 else { return true }
        let last = Date(timeIntervalSince1970: TimeInterval(number(lastAskedKey, in: store)))
        return times < mostTimes && now.timeIntervalSince(last) >= pause
    }

    /// The question is on screen. Counted then, so one that is never answered doesn't come
    /// back at every launch.
    public static func asked(store: BrowserStore, now: Date = Date()) throws {
        try store.setSetting(timesAskedKey, to: String(number(timesAskedKey, in: store) + 1))
        try store.setSetting(lastAskedKey, to: String(Int(now.timeIntervalSince1970)))
    }

    private static func number(_ key: String, in store: BrowserStore) -> Int {
        ((try? store.setting(key)) ?? nil).flatMap(Int.init) ?? 0
    }

    /// Whether macOS can keep opening the app at `path`: not on a disk image, nor in the
    /// hidden copy macOS runs a freshly downloaded app from (App Translocation).
    public static func isInstalled(path: String) -> Bool {
        !path.hasPrefix("/Volumes/") && !path.contains("/AppTranslocation/")
    }
}

/// Links and files other apps ask Usun to open.
public enum IncomingLink {
    static let pageExtensions: Set<String> = ["html", "htm", "xhtml", "xht", "shtml"]

    /// Web addresses and web page files only: another app must not reach chrome://,
    /// javascript: or data: pages through Usun.
    public static func isAllowed(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "http", "https": !(url.host ?? "").isEmpty
        case "file": pageExtensions.contains(url.pathExtension.lowercased())
        default: false
        }
    }
}
