import AppKit
import UsunCore

/// One tab in the sidebar. Its Chromium browser (`tab`) is created only when the tab is
/// first shown or opened in the background, so restored tabs cost nothing until clicked.
final class TabViewModel: NSObject, ObservableObject, Identifiable, UBTabDelegate {
    let id: String
    @Published private(set) var record: TabRecord
    @Published private(set) var isLoading = false
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var favicon: NSImage?
    @Published private(set) var isCrashed = false
    /// Requests the engine blocked on the current page (the address pill's shield).
    @Published private(set) var blockedCount = 0
    /// Changes whenever the tab's DevTools open, close or move (the window lays them out).
    @Published private(set) var devToolsRevision = 0
    private(set) var tab: UBTab?

    /// The record changed (URL, title, name or last use): the window saves.
    var onChange: (() -> Void)?
    /// The browser closed; the tab can no longer show anything.
    var onClosed: ((TabViewModel) -> Void)?
    /// The page asked for a new tab (URL, open in background).
    var onWantsNewTab: ((TabViewModel, URL, Bool) -> Void)?
    /// The page's context menu asked for View Source.
    var onWantsViewSource: ((TabViewModel) -> Void)?
    /// The main frame committed a different page (a visit, for the history). Only
    /// committed addresses count: a request that redirects reports where it ended up.
    var onVisit: ((TabViewModel, String) -> Void)?
    /// The committed page's title (URL, title): when the title changes or a load
    /// finishes. Never on the address change itself, when CEF still reports the previous
    /// page's title (or, after pushState, the old title for the new URL).
    var onTitle: ((TabViewModel, String, String) -> Void)?
    /// The last committed page reported as a visit.
    private var visitedURL = ""
    /// The title and loading state at the last state change.
    private var lastTitle = ""
    private var wasLoading = false

    init(record: TabRecord) {
        id = record.id
        self.record = record
        super.init()
    }

    var url: String { record.url }
    var displayTitle: String { record.displayTitle }
    var isLoaded: Bool { tab != nil }

    /// Creates the browser if it doesn't exist yet. Returns false if Chromium could not.
    @discardableResult
    func load(in profile: UBProfileContext) -> Bool {
        if let tab { return !tab.isClosed }
        let tab = UBTab(url: record.url.isEmpty ? "about:blank" : record.url, profile: profile)
        tab.delegate = self
        self.tab = tab
        return !tab.isClosed
    }

    /// Marks the tab as used now (the 12-hour archive rule counts from here).
    func touch(_ date: Date) {
        update { $0.lastActive = date }
    }

    func update(_ change: (inout TabRecord) -> Void) {
        var next = record
        change(&next)
        guard next != record else { return }
        record = next
        onChange?()
    }

    // MARK: UBTabDelegate

    func tabDidChangeState(_ tab: UBTab) {
        update { record in
            record.url = tab.url
            // Keep a restored title until the page has its own.
            if !tab.title.isEmpty { record.title = tab.title }
        }
        if isLoading != tab.isLoading { isLoading = tab.isLoading }
        if canGoBack != tab.canGoBack { canGoBack = tab.canGoBack }
        if canGoForward != tab.canGoForward { canGoForward = tab.canGoForward }
        if favicon !== tab.favicon { favicon = tab.favicon }
        if isCrashed != tab.isCrashed { isCrashed = tab.isCrashed }
        if blockedCount != tab.blockedCount { blockedCount = tab.blockedCount }
        let titleChanged = tab.title != lastTitle
        let finishedLoading = wasLoading && !tab.isLoading
        lastTitle = tab.title
        wasLoading = tab.isLoading
        if !visitedURL.isEmpty, titleChanged || finishedLoading {
            onTitle?(self, visitedURL, tab.title)
        }
    }

    func tab(_ tab: UBTab, didCommitURL url: String) {
        guard !url.isEmpty, url != visitedURL else { return }
        visitedURL = url
        onVisit?(self, url)
    }

    func tabDidClose(_ tab: UBTab) {
        onClosed?(self)
    }

    func tab(_ tab: UBTab, wantsNewTabWithURL url: String, background: Bool) {
        guard let target = URL(string: url) else { return }
        onWantsNewTab?(self, target, background)
    }

    func tabWants(toViewSource tab: UBTab) {
        onWantsViewSource?(self)
    }

    func tabRendererDidCrash(_ tab: UBTab) {
        isCrashed = true
    }

    func tabDevToolsDidChange(_ tab: UBTab) {
        devToolsRevision += 1
    }

    /// DevTools' own Dock side menu (or its ⇧⌘D): open them there next time too.
    func tab(_ tab: UBTab, devToolsDidMoveTo dock: UBDevToolsDock) {
        DevToolsSettings.shared.choose(DevToolsDock(dock))
    }
}
