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
    /// The tab's state changed: the Bool is true when it shows a different page from the
    /// last one reported (a visit, for the history).
    var onPageChange: ((TabViewModel, Bool) -> Void)?
    /// The last page reported as a visit.
    private var visitedURL = ""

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
        let isNewPage = !tab.url.isEmpty && tab.url != visitedURL
        if isNewPage { visitedURL = tab.url }
        onPageChange?(self, isNewPage)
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
