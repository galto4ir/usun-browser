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
    /// The page's live icon, else the one saved for its site (`FaviconCache`), else nil.
    @Published private(set) var favicon: NSImage?
    @Published private(set) var isCrashed = false
    /// The last crash of this tab's page, to report; nil if it ended on purpose (the Task
    /// Manager, the system reclaiming memory).
    private(set) var lastCrash: CrashReport?
    /// The page has not handled input for 15 s or more (see UBTab.isUnresponsive).
    @Published private(set) var isUnresponsive = false
    /// Requests the engine blocked on the current page (the address pill's shield).
    @Published private(set) var blockedCount = 0
    /// How the page came over the network (the address pill's lock).
    @Published private(set) var connection = UBConnection.none
    /// One of the page's videos plays in the picture-in-picture window (the sidebar lists it).
    @Published private(set) var isInPictureInPicture = false {
        didSet { PictureInPictureTracker.shared.update(self, inPictureInPicture: isInPictureInPicture) }
    }
    /// Changes whenever the tab's DevTools open, close or move (the window lays them out).
    @Published private(set) var devToolsRevision = 0
    /// The page's browser; nil while the tab isn't loaded (restored and never shown, or
    /// asleep). The row draws an unloaded tab dimmed, so a change is published.
    private(set) var tab: UBTab? {
        willSet { if (newValue == nil) != (tab == nil) { objectWillChange.send() } }
    }

    /// A Today tab of the main window that was moved to another window: quitting puts it back
    /// (other windows' Today tabs aren't saved).
    var returnsToMainWindow = false

    /// The record changed (URL, title, name or last use): the window saves.
    var onChange: (() -> Void)?
    /// The browser closed; the tab can no longer show anything.
    var onClosed: ((TabViewModel) -> Void)?
    /// The page asked for a new tab (URL, open in background).
    var onWantsNewTab: ((TabViewModel, URL, Bool) -> Void)?
    /// Right-click › Open Link in New Window.
    var onWantsNewWindow: ((TabViewModel, URL) -> Void)?
    /// Right-click › Open Link in Split View, and whether there is room for it.
    var onWantsSplit: ((TabViewModel, URL) -> Void)?
    var canSplit: (() -> Bool)?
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
    /// Site icons on disk (nil: none are read or saved).
    private let favicons: FaviconCache?
    /// The browser's icon for the page, and the saved one for the host it was read for.
    private var liveFavicon: NSImage?
    private var cachedFavicon: NSImage?
    private var cachedHost: String?

    /// Find in Page (⌘F).
    private(set) lazy var find = FindSession { [weak self] in self?.tab }
    /// The find bar closed: the window hands the keyboard to the page.
    var onWantsPageFocus: (() -> Void)?

    init(record: TabRecord, favicons: FaviconCache? = nil) {
        id = record.id
        self.record = record
        self.favicons = favicons
        super.init()
        readCachedFavicon()
    }

    var url: String { record.url }
    var displayTitle: String { record.displayTitle }
    var isLoaded: Bool { tab != nil }
    /// A tab of an incognito window: app-wide code must not record anything about it.
    var isIncognito: Bool { ProfileRecord.isIncognito(record.profileID) }

    /// The memory of the renderer process the page runs in, in bytes (nil while it isn't
    /// loaded or before the page has started loading). Read when asked, e.g. on hover.
    var processMemory: UInt64? {
        guard let pid = tab?.rendererPID, pid > 0 else { return nil }
        return MemoryMeter.footprint(of: pid)
    }

    /// The renderer process the page runs in (nil while it has none).
    var rendererPID: Int32? {
        guard let pid = tab?.rendererPID, pid > 0 else { return nil }
        return pid
    }

    /// Ends the page's renderer at once (Task Manager's End Process): the page shows as
    /// crashed, with Reload. Tabs sharing the process end with it.
    func forceQuit() { tab?.forceQuitRenderer() }

    /// Creates the browser if it doesn't exist yet. Returns false if Chromium could not.
    @discardableResult
    func load(in profile: UBProfileContext) -> Bool {
        if let tab { return !tab.isClosed }
        let tab = UBTab(url: record.url.isEmpty ? "about:blank" : record.url, profile: profile)
        tab.delegate = self
        self.tab = tab
        return !tab.isClosed
    }

    /// Lets go of the browser (closing it if it isn't closed yet), keeping the record: the
    /// tab shows its saved icon and loads its URL again on the next `load`. For favorites.
    func unload() {
        guard let tab else { return }
        find.close()
        PasswordController.shared.tabEnded(self)
        PermissionController.shared.pageLeft(self)
        tab.delegate = nil
        if !tab.isClosed { tab.close() }
        self.tab = nil
        visitedURL = ""
        lastTitle = ""
        wasLoading = false
        liveFavicon = nil
        if favicon !== cachedFavicon { favicon = cachedFavicon }
        if isLoading { isLoading = false }
        if canGoBack { canGoBack = false }
        if canGoForward { canGoForward = false }
        if isCrashed { isCrashed = false }
        if blockedCount != 0 { blockedCount = 0 }
        if connection != .none { connection = .none }
        devToolsRevision += 1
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

    /// Another window renamed the link, or gave it its address or title: shown here too,
    /// without telling `onChange` (the window has it already).
    func adopt(_ other: TabRecord) {
        guard record.url != other.url || record.title != other.title || record.customTitle != other.customTitle
        else { return }
        record = other
        if favicon == nil { cachedHost = nil }  // the other window may have saved one since
        readCachedFavicon()
    }

    // MARK: Site icons

    /// Reads the saved icon of the page's host, when the host changed since the last read.
    private func readCachedFavicon() {
        guard let favicons else { return }
        let host = URLComponents(string: record.url)?.host?.lowercased()
        guard host != cachedHost else { return }
        cachedHost = host
        cachedFavicon = favicons.pngData(forURL: record.url, profileID: record.profileID).flatMap(NSImage.init(data:))
        if liveFavicon == nil, favicon !== cachedFavicon { favicon = cachedFavicon }
    }

    /// Saves the page's live icon for its host (http and https pages; at most 64 × 64,
    /// as PNG), off the main thread. The cache writes nothing if it is unchanged.
    private func saveFavicon(_ image: NSImage) {
        guard let favicons, let data = Self.pngData(image) else { return }
        let url = record.url
        let profileID = record.profileID
        cachedFavicon = image
        DispatchQueue.global(qos: .utility).async {
            do {
                try favicons.store(data, forURL: url, profileID: profileID)
            } catch {
                NSLog("Usun: could not save a site icon: %@", "\(error)")
            }
        }
    }

    /// Saves the icon the tab shows (live or saved) again, for its host: after History ›
    /// Clear History removed the profile's saved icons, open tabs keep theirs.
    func saveShownFavicon() {
        if let favicon { saveFavicon(favicon) }
    }

    /// `image` as PNG data, scaled down to at most 64 × 64 pixels.
    static func pngData(_ image: NSImage) -> Data? {
        let pixels = image.representations.map { max($0.pixelsWide, $0.pixelsHigh) }.max() ?? 0
        let side = min(64, max(16, pixels > 0 ? pixels : Int(max(image.size.width, image.size.height))))
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        bitmap.size = NSSize(width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy, fraction: 1)
        context.flushGraphics()
        return bitmap.representation(using: .png, properties: [:])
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
        readCachedFavicon()
        if liveFavicon !== tab.favicon {
            liveFavicon = tab.favicon
            if let live = tab.favicon { saveFavicon(live) }
        }
        let shown = liveFavicon ?? cachedFavicon
        if favicon !== shown { favicon = shown }
        if isCrashed != tab.isCrashed { isCrashed = tab.isCrashed }
        if isCrashed { find.close() }
        if isUnresponsive != tab.isUnresponsive { isUnresponsive = tab.isUnresponsive }
        let connection = tab.connection
        if self.connection != connection { self.connection = connection }
        if blockedCount != tab.blockedCount { blockedCount = tab.blockedCount }
        if isInPictureInPicture != tab.isInPictureInPicture { isInPictureInPicture = tab.isInPictureInPicture }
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
        // Another page (not a place in this one, nor a change the page made itself).
        if tab.isLoading, url.prefix(while: { $0 != "#" }) != visitedURL.prefix(while: { $0 != "#" }) { find.close() }
        visitedURL = url
        PasswordController.shared.hidePicker(of: self)
        PermissionController.shared.pageLeft(self, for: url)
        onVisit?(self, url)
    }

    func tab(_ tab: UBTab, loginEvent event: UBLoginEvent) {
        PasswordController.shared.handle(event, in: self)
    }

    func tab(_ tab: UBTab, foundMatch active: Int, of count: Int, isFinal: Bool) {
        find.result(active: active, count: count, isFinal: isFinal)
    }

    /// Whether ⌘F can search the tab: a loaded web page.
    var canFind: Bool {
        guard let tab, !tab.isClosed, !isCrashed else { return false }
        return !url.isEmpty && url != "about:blank" && InternalPage(url: url) == nil
    }

    func tab(_ tab: UBTab, requestsPermission request: UBPermissionRequest) {
        PermissionController.shared.handle(request, in: self)
    }

    func tab(_ tab: UBTab, permissionRequestEnded request: UBPermissionRequest) {
        PermissionController.shared.ended(request)
    }

    func tab(_ tab: UBTab, notification: UBPageNotification) {
        SiteNotifications.shared.handle(notification, in: self)
    }

    func tabDidClose(_ tab: UBTab) {
        PasswordController.shared.tabEnded(self)
        PermissionController.shared.pageLeft(self)
        onClosed?(self)
    }

    func tab(_ tab: UBTab, wantsNewTabWithURL url: String, background: Bool) {
        guard let target = URL(string: url) else { return }
        onWantsNewTab?(self, target, background)
    }

    /// "Back to tab" in the picture-in-picture window: the window holding this tab shows it.
    static let wantsToBeShown = Notification.Name("UsunTabWantsToBeShown")

    func tabWants(toBeShown tab: UBTab) {
        NotificationCenter.default.post(name: Self.wantsToBeShown, object: self)
    }

    func tabWants(toViewSource tab: UBTab) {
        onWantsViewSource?(self)
    }

    func tab(_ tab: UBTab, wantsExternalURL url: String, userGesture: Bool, requester: String) {
        ExternalLinks.shared.handle(url, userGesture: userGesture, requester: requester,
                                    profileID: record.profileID, window: tab.view.window)
    }

    /// An address the user typed or picked: loads here, or opens in the app it belongs to.
    func open(_ address: String) {
        guard let tab else { return }
        if let url = URL(string: address), ExternalLinks.shared.openChosen(url, window: tab.view.window) { return }
        tab.loadURL(address)
    }

    func tab(_ tab: UBTab, menuItemsFor target: UBPageMenuTarget) -> [UBPageMenuItem] {
        let media: PageMenuTarget.Media = switch target.media {
        case .image: .image
        case .video: .video
        case .audio: .audio
        default: .none
        }
        let menu = PageMenu(
            for: PageMenuTarget(pageURL: target.pageURL, linkURL: target.linkURL, mediaURL: target.mediaURL,
                                media: media, selection: target.selection),
            resolver: SearchSettings.shared.resolver, canSplit: canSplit?() ?? false
        )
        let item = { [weak self] (item: PageMenuItem, followsCopy: Bool) in
            UBPageMenuItem(title: item.title, followsCopy: followsCopy) { self?.perform(item.action) }
        }
        let separator = [UBPageMenuItem(title: "", followsCopy: false, action: nil)]
        return Array(menu.groups.map { $0.map { item($0, false) } }.joined(separator: separator))
            + (menu.search.map { [item($0, true)] } ?? [])
    }

    private func perform(_ action: PageMenuAction) {
        switch action {
        case .openInNewTab(let url): onWantsNewTab?(self, url, true)
        case .openInNewWindow(let url): onWantsNewWindow?(self, url)
        case .openInSplit(let url): onWantsSplit?(self, url)
        case .show(let url): onWantsNewTab?(self, url, false)
        case .download(let address): tab?.startDownload(ofURL: address)
        case .copyImage(let address): tab?.copyImage(atURL: address)
        case .copyText(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }

    func tabRendererDidCrash(_ tab: UBTab) {
        lastCrash = CrashReporter.shared.pageCrashed(
            // An incognito page is logged without its site.
            url: isIncognito ? "" : tab.url, status: tab.terminationStatus, code: tab.terminationCode)
        isCrashed = true
    }

    func tabDevToolsDidChange(_ tab: UBTab) {
        devToolsRevision += 1
    }

    /// Moved from inside DevTools (its Dock side buttons or the frontend's own dock
    /// shortcut, not the app's Toggle Dock ⌥⇧⌘D): open them there next time too.
    func tab(_ tab: UBTab, devToolsDidMoveTo dock: UBDevToolsDock) {
        DevToolsSettings.shared.choose(DevToolsDock(dock))
    }
}
