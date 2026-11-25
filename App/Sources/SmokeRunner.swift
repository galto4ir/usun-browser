import AppKit
import UsunCore

/// Runs one smoke scenario (see SmokeConfig.Scenario), writes the result, then quits.
/// It polls every 0.1 s: profile switches replace the WindowState it would observe.
final class SmokeRunner {
    static let firstPageTitle = "Usun Smoke OK"
    static let secondPageName = "tab-two.html"
    static let cookieURL = "https://isolation.usun.test/"
    static let cookieName = "usun_isolation"

    private let config: SmokeConfig
    private let session: WindowSession
    private var state: WindowState { session.current }
    private weak var window: NSWindow?
    private let started = Date()
    private var timer: Timer?
    private var finished = false
    private var openedSecondTab = false
    private var startedProfiles = false
    private var openedDevTools = false
    /// nil until the cookie check has run: "ok" or what went wrong.
    private var cookieResult: String?

    init(config: SmokeConfig, session: WindowSession, window: NSWindow?) {
        self.config = config
        self.session = session
        self.window = window
    }

    func start() {
        if config.scenario == .sessionCheck, let problem = restoredSessionProblem() {
            return fail(problem)
        }
        if config.scenario == .profilesCheck {
            if let problem = restoredProfilesProblem() { return fail(problem) }
            checkCookies()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.check()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + config.timeout) { [weak self] in
            self?.finish(ok: false)
        }
    }

    private func check() {
        guard !finished, let selected = state.selected else { return }
        // The live page title, not the record: a restored record already has the saved
        // title, and the check runs must see the page really load.
        let title = selected.tab?.title ?? ""
        let onFirstProfile = state.profileRecord.id == ProfileRecord.firstProfile.id
        switch config.scenario {
        case .page, .sessionCheck:
            if title == config.expectedTitle { finish(ok: true) }
        case .sessionWrite:
            if !openedSecondTab, title == Self.firstPageTitle {
                openedSecondTab = true
                state.newTab(url: secondPageURL)
            } else if openedSecondTab, title == config.expectedTitle {
                finish(ok: true)
            }
        case .profilesWrite:
            if !startedProfiles, onFirstProfile, title == Self.firstPageTitle {
                startedProfiles = true
                startProfilesWrite()
            } else if startedProfiles, !onFirstProfile, title == config.expectedTitle, let cookieResult {
                cookieResult == "ok" ? flushThenFinish() : fail(cookieResult)
            }
        case .profilesCheck:
            if !onFirstProfile, title == config.expectedTitle, let cookieResult {
                cookieResult == "ok" ? finish(ok: true) : fail(cookieResult)
            }
        case .devtools:
            guard let tab = selected.tab else { return }
            if !openedDevTools, title == config.expectedTitle {
                openedDevTools = true
                tab.showDevTools()
            } else if openedDevTools, tab.hasDevTools, let devToolsWindow = tab.devToolsWindow,
                      devToolsWindow.isVisible, devToolsWindow.identifier != nil,
                      devToolsWindow.title == devToolsTitle {
                // The engine has set the window up (identifier, then title).
                if let problem = devToolsProblem(tab) { return fail(problem) }
                finish(ok: true)  // quits with DevTools still open
            }
        }
    }

    private var devToolsTitle: String { "DevTools \u{2014} \(config.expectedTitle)" }

    /// devtools: the DevTools window must be CEF's own window, titled after the page, and
    /// in the tab's profile.
    private func devToolsProblem(_ tab: UBTab) -> String? {
        guard let window = tab.devToolsWindow else { return "no DevTools window" }
        guard window.identifier?.rawValue == UBTab.devToolsWindowIdentifier else {
            return "the DevTools window has no DevTools identifier"
        }
        guard tab.devToolsSharesProfile else { return "DevTools does not use the tab's profile" }
        return nil
    }

    private var secondPageURL: URL {
        config.url.deletingLastPathComponent().appendingPathComponent(Self.secondPageName)
    }

    /// profiles-write: a persistent cookie in profile 1, then profile 2 with tab-two.html.
    private func startProfilesWrite() {
        let profiles = session.profiles
        guard let first = profiles.context(for: ProfileRecord.firstProfile.id) else {
            return fail("no context for the first profile")
        }
        let cookie = UBCookie(name: Self.cookieName, value: "first")
        cookie.expires = Date().addingTimeInterval(86_400)  // persistent: the check run reads it
        first.setCookie(cookie, forURL: Self.cookieURL) { [weak self] success in
            guard let self else { return }
            guard success else { return self.fail("Chromium refused the test cookie") }
            do {
                let second = try profiles.create(name: "Smoke Two", icon: "🪐", color: "#6aa8ff")
                guard self.session.switchTo(second.id) else {
                    return self.fail("could not switch to the new profile")
                }
                self.state.newTab(url: self.secondPageURL)
                self.checkCookies()
            } catch {
                self.fail("could not create a profile: \(error)")
            }
        }
    }

    /// The cookie must be in profile 1 and not in profile 2.
    private func checkCookies() {
        let profiles = session.profiles
        let ids = profiles.profiles.map(\.id)
        guard ids.count == 2, ids[0] == ProfileRecord.firstProfile.id,
              let first = profiles.context(for: ids[0]), let second = profiles.context(for: ids[1])
        else { return fail("expected 2 profiles, found \(ids)") }
        first.cookies(forURL: Self.cookieURL) { [weak self] firstCookies in
            second.cookies(forURL: Self.cookieURL) { secondCookies in
                guard let self else { return }
                let firstValue = firstCookies.first { $0.name == Self.cookieName }?.value
                if firstValue != "first" {
                    self.cookieResult = "profile 1 lost its cookie (found \(firstValue ?? "none"))"
                } else if secondCookies.contains(where: { $0.name == Self.cookieName }) {
                    self.cookieResult = "the cookie leaked into profile 2"
                } else {
                    self.cookieResult = "ok"
                }
            }
        }
    }

    /// session-check: the previous run's two tabs must be back in order, the second one
    /// selected, and the first one not loaded (restored tabs load only when shown).
    private func restoredSessionProblem() -> String? {
        let tabs = state.list.all
        let urls = tabs.map(\.url)
        guard tabs.count == 2, urls[0].hasSuffix("/smoke.html"), urls[1].hasSuffix("/" + Self.secondPageName) else {
            return "restored tabs are \(urls)"
        }
        guard state.selectedID == tabs[1].id else {
            return "the second tab is not selected"
        }
        guard state.model(tabs[0].id)?.isLoaded == false else {
            return "the first tab loaded although it was not selected"
        }
        return nil
    }

    /// profiles-check: profile 2 is shown again with tab-two.html selected, and profile 1's
    /// saved tabs are still just smoke.html.
    private func restoredProfilesProblem() -> String? {
        let profiles = session.profiles
        guard profiles.profiles.count == 2 else {
            return "expected 2 profiles, found \(profiles.profiles.map(\.id))"
        }
        guard state.profileRecord.id != ProfileRecord.firstProfile.id else {
            return "the main window shows profile 1, not the profile it showed last"
        }
        guard state.selected?.url.hasSuffix("/" + Self.secondPageName) == true else {
            return "profile 2's selected tab is \(state.selected?.url ?? "none")"
        }
        let firstTabs = ((try? profiles.store.openTabs(profileID: ProfileRecord.firstProfile.id)) ?? []).map(\.url)
        guard firstTabs.count == 1, firstTabs[0].hasSuffix("/smoke.html") else {
            return "profile 1's saved tabs are \(firstTabs)"
        }
        return nil
    }

    /// Writes profile 1's cookies to disk before quitting, so the check run finds them.
    private func flushThenFinish() {
        guard let first = session.profiles.context(for: ProfileRecord.firstProfile.id) else {
            return finish(ok: true)
        }
        first.flushCookies { [weak self] in self?.finish(ok: true) }
    }

    private func fail(_ problem: String) {
        NSLog("Usun smoke: %@", problem)
        finish(ok: false)
    }

    private func finish(ok: Bool) {
        guard !finished else { return }
        finished = true
        timer?.invalidate()
        // Only this window may be on screen: anything else is a stray popup. The devtools
        // run's DevTools window is expected (and checked above).
        let devToolsWindow = config.scenario == .devtools ? state.selected?.tab?.devToolsWindow : nil
        if config.scenario == .devtools, !ok {
            NSLog("Usun smoke: DevTools opened: \(state.selected?.tab?.hasDevTools ?? false), "
                + "window: \(devToolsWindow.map { "\"\($0.title)\" \($0.identifier?.rawValue ?? "no id")" } ?? "none")")
        }
        let strays = NSApp.windows.filter { $0.isVisible && $0 !== window && $0 !== devToolsWindow }
        if !strays.isEmpty {
            NSLog("Usun smoke: \(strays.count) unexpected window(s) open: \(strays.map { $0.frame })")
        }
        // A page run opens exactly one tab: popup.html's gesture-less popups must not add
        // any. Nor may DevTools count as a tab.
        let urls = state.list.all.map(\.url)
        let tabsOK = ![.page, .devtools].contains(config.scenario) || urls.count == 1
        if !tabsOK {
            NSLog("Usun smoke: expected 1 tab, found \(urls.count): \(urls)")
        }
        // The brand fonts must be bundled and registered (Task 6).
        let fontsOK = NSFont(name: "Inter", size: 12) != nil && NSFont(name: "Sora", size: 12) != nil
        if !fontsOK {
            NSLog("Usun smoke: the Inter and Sora fonts are not available")
        }
        let result = SmokeConfig.Result(
            ok: ok && strays.isEmpty && tabsOK && fontsOK,
            title: state.selected?.tab?.title ?? state.selected?.record.title ?? "",
            url: state.selected?.url ?? "",
            elapsedMs: Int(Date().timeIntervalSince(started) * 1000)
        )
        do {
            try config.write(result)
        } catch {
            NSLog("Usun smoke: could not write result: \(error)")
        }
        // Not from inside a callback: quit on the next run-loop turn.
        DispatchQueue.main.async {
            NSApp.terminate(nil)
        }
    }
}
