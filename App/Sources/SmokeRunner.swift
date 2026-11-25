import AppKit
import Combine
import UsunCore

/// Runs one smoke scenario (see SmokeConfig.Scenario), writes the result, then quits.
final class SmokeRunner {
    static let firstPageTitle = "Usun Smoke OK"
    static let secondPageName = "tab-two.html"

    private let config: SmokeConfig
    private let session: WindowSession
    private var state: WindowState { session.current }
    private weak var window: NSWindow?
    private let started = Date()
    private var cancellable: AnyCancellable?
    private var finished = false
    private var openedSecondTab = false

    init(config: SmokeConfig, session: WindowSession, window: NSWindow?) {
        self.config = config
        self.session = session
        self.window = window
    }

    func start() {
        if config.scenario == .sessionCheck, let problem = restoredSessionProblem() {
            NSLog("Usun smoke: %@", problem)
            finish(ok: false)
            return
        }
        // Check after every change, on the next run-loop turn (objectWillChange fires before it).
        cancellable = state.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.check() }
        }
        DispatchQueue.main.async { [weak self] in self?.check() }
        DispatchQueue.main.asyncAfter(deadline: .now() + config.timeout) { [weak self] in
            self?.finish(ok: false)
        }
    }

    private func check() {
        guard !finished, let selected = state.selected else { return }
        // The live page title, not the record: a restored record already has the saved
        // title, and session-check must see the page really load.
        let title = selected.tab?.title ?? ""
        switch config.scenario {
        case .page, .sessionCheck:
            if title == config.expectedTitle { finish(ok: true) }
        case .sessionWrite:
            if !openedSecondTab, title == Self.firstPageTitle {
                openedSecondTab = true
                let second = config.url.deletingLastPathComponent().appendingPathComponent(Self.secondPageName)
                state.newTab(url: second)
            } else if openedSecondTab, title == config.expectedTitle {
                finish(ok: true)
            }
        case .profilesWrite, .profilesCheck:
            // Not implemented until the SmokeRunner rewrite (Plan 2B Tasks 7 and 8).
            finish(ok: false)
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

    private func finish(ok: Bool) {
        guard !finished else { return }
        finished = true
        // Only this window may be on screen: anything else is a stray popup.
        let strays = NSApp.windows.filter { $0.isVisible && $0 !== window }
        if !strays.isEmpty {
            NSLog("Usun smoke: \(strays.count) unexpected window(s) open: \(strays.map { $0.frame })")
        }
        // A page run opens exactly one tab: popup.html's gesture-less popups must not add any.
        let urls = state.list.all.map(\.url)
        let tabsOK = config.scenario != .page || urls.count == 1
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
            title: state.selected?.record.title ?? "",
            url: state.selected?.url ?? "",
            elapsedMs: Int(Date().timeIntervalSince(started) * 1000)
        )
        do {
            try config.write(result)
        } catch {
            NSLog("Usun smoke: could not write result: \(error)")
        }
        // Not from inside a publisher callback: quit on the next run-loop turn.
        DispatchQueue.main.async {
            NSApp.terminate(nil)
        }
    }
}
