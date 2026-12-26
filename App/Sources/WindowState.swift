import AppKit
import Combine
import UsunCore

/// The tabs of one window: their sidebar order (`list`), the live TabViewModels and the
/// selection. The main window (`store` set) saves itself 1 s after each change and
/// archives idle Today tabs; extra windows (⌘N) have no store and are not restored.
/// Favorites, Pinned and folders are the same in every window (`SidebarSync`).
final class WindowState: ObservableObject {
    let profileRecord: ProfileRecord
    let profile: UBProfileContext
    /// The profile's history and bookmarks (every window has them, extra windows too).
    let history: HistoryStore?
    let bookmarks: BookmarkStore?
    var resolver: AddressResolver { SearchSettings.shared.resolver }
    private let store: BrowserStore?
    /// The other windows' links follow this one's, and the other way round (nil: the saved
    /// tabs couldn't be read, so this window's stay its own).
    private let sidebars: SidebarSync?
    /// True while this window takes over another's links (nothing to tell the others).
    private var isAdopting = false
    /// Site icons on disk: tabs that haven't loaded show their saved icon.
    private let favicons: FaviconCache?
    private let now: () -> Date

    @Published private(set) var list: TabList {
        didSet {
            guard let sidebars, !isAdopting, !isShuttingDown, !list.sharesSameItems(as: oldValue) else { return }
            sidebars.changed(self)
        }
    }
    @Published private(set) var selectedID: String?
    @Published var sidebarVisible = true
    /// The folder whose title the sidebar is editing in place (a new folder starts so).
    @Published var renamingFolderID: String?
    /// Where a drag over this sidebar would drop. Its own object: it changes many times
    /// during a drag, and only the sidebar draws it.
    let dropMarker = DropMarker()

    private(set) var models: [String: TabViewModel] = [:]
    private var closedTabs = ClosedTabStack()
    private var initialSelection: String?
    private var selectedSink: AnyCancellable?
    private var saveWork: DispatchWorkItem?
    private var archiveTimer: Timer?
    private var sleepTimer: Timer?
    /// Set once the window is closing or the app is quitting: browsers closing after
    /// that must not change the saved session.
    private(set) var isShuttingDown = false
    /// When each tab last asked for a new tab (one tab per user action, see onWantsNewTab).
    private var lastNewTabRequest: [String: Date] = [:]
    /// A background tab being closed (it was selected first, see closeTab) and the tab
    /// to go back to once it has closed.
    private var closingBackgroundTab: (id: String, returnTo: String)?
    /// The last close from the sidebar or ⌘W, which ⌘Z undoes (see `undoClose`).
    private(set) var lastClose: UndoableClose?

    /// A close ⌘Z can take back: a favorite or pinned tab that was unloaded (it loads
    /// again), or a tab that left the sidebar (it comes back where it was, with its id).
    enum UndoableClose {
        case unloaded(id: String)
        case removed(TabRecord)
    }

    /// A page may ask for at most one new tab in this time (one per user action).
    static let newTabRequestInterval: TimeInterval = 0.5

    /// The selected tab changed (nil: no tabs left); the window shows its view.
    var onSelectionChange: ((TabViewModel?) -> Void)?
    /// Asks the user (a sheet on the window) whether to delete `folder` and the `count`
    /// tabs in it; calls the closure only if they agree.
    var onConfirmDeleteFolder: ((_ folder: FolderRecord, _ count: Int, _ delete: @escaping () -> Void) -> Void)?

    init(
        profileRecord: ProfileRecord,
        profile: UBProfileContext,
        store: BrowserStore?,
        sidebars: SidebarSync? = nil,
        history: HistoryStore? = nil,
        bookmarks: BookmarkStore? = nil,
        favicons: FaviconCache? = nil,
        restoredTabs: [TabRecord] = [],
        restoredFolders: [FolderRecord] = [],
        restoredSplits: [SplitRecord] = [],
        selectedID: String? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.profileRecord = profileRecord
        self.profile = profile
        self.store = store
        self.sidebars = sidebars
        self.history = history
        self.bookmarks = bookmarks
        self.favicons = favicons
        self.now = now
        let list = TabList(restoredTabs, folders: restoredFolders, splits: restoredSplits)
        self.list = list
        // An extra window starts on a new tab, not on one of the links.
        initialSelection = store == nil ? nil
            : selectedID.flatMap { list.contains(id: $0) ? $0 : nil } ?? list.tab(forShortcut: 1)?.id
        for record in list.all {
            register(makeModel(record))
        }
        sidebars?.add(self)
    }

    var selected: TabViewModel? { selectedID.flatMap { models[$0] } }

    /// The window shows this profile. A profile it holds without showing (left, or prepared
    /// beside the shown one) lets its selected tab sleep too, idle from when it was left.
    var isShownInWindow = false

    /// The window switched away from this profile: its selected tab counts as used until now.
    func didHide() {
        isShownInWindow = false
        selected?.touch(now())
    }
    var canReopenClosedTab: Bool { !closedTabs.isEmpty }
    /// True for the main window, whose tabs are saved and restored.
    var isSaved: Bool { store != nil }

    func model(_ id: String) -> TabViewModel? { models[id] }

    /// Shows the restored selection. Call once the window is ready to display it.
    /// The tab selected, or before the state is first shown, the one it will select.
    var selectionToShow: String? { selectedID ?? initialSelection }

    /// A profile prepared in the background: loads the tab it will select when first shown
    /// (and the rest of its split), without selecting it, so the switch shows a ready page.
    func preloadInitialTab() {
        guard !isShuttingDown, let id = initialSelection, models[id] != nil else { return }
        let ids = list.split(containing: id)?.layout.tabIDs ?? [id]
        for tabID in ids {
            models[tabID]?.load(in: profile)
        }
    }

    func showInitialTab() {
        if let id = initialSelection, models[id] != nil {
            select(id)
        } else {
            onSelectionChange?(nil)
        }
        initialSelection = nil
    }

    /// A page's saved icon in this Profile (the History page).
    func savedIcon(forURL url: String) -> NSImage? {
        favicons?.pngData(forURL: url, profileID: profileRecord.id).flatMap(NSImage.init(data:))
    }

    /// The start page's sites: this Profile's most visited, with their saved icons.
    func startPageSites(limit: Int = 8) -> [StartPageSite] {
        let sites = (try? history?.topSites(profileID: profileRecord.id, limit: limit)) ?? []
        return sites.map { site in
            StartPageSite(site: site, icon: favicons?.pngData(forURL: site.url, profileID: profileRecord.id)
                .flatMap(NSImage.init(data:)))
        }
    }

    // MARK: Opening, selecting, closing

    /// Opens a tab (none once the window is shutting down: returns nil).
    @discardableResult
    func newTab(url: URL? = nil, after afterID: String? = nil, select shouldSelect: Bool = true) -> TabViewModel? {
        guard !isShuttingDown else { return nil }
        // Another app's link opens there: no empty tab stays behind.
        if let url, ExternalLinks.shared.openChosen(url, window: selected?.tab?.view.window ?? NSApp.keyWindow) { return nil }
        let date = now()
        let record = TabRecord(
            profileID: profileRecord.id, url: url?.absoluteString ?? "about:blank",
            lastActive: date, created: date
        )
        let model = makeModel(record)
        register(model)
        list.add(record, after: afterID)
        if shouldSelect {
            select(model.id)
        } else {
            // Loads in the background: its view stays out of the window until selected.
            model.load(in: profile)
        }
        scheduleSave()
        return model
    }

    /// The page source of tab `id` (`view-source:` + its URL), as a new tab next to it in
    /// the same profile. Nil if that tab has no page whose source makes sense.
    @discardableResult
    func viewSource(of id: String) -> TabViewModel? {
        guard let model = models[id], let url = AddressResolver.viewSourceURL(for: model.url) else { return nil }
        return newTab(url: url, after: id)
    }

    /// The window opens its command bar (⌘T, ⌘L, a click on the address, a new profile).
    var onCommandBarRequest: ((CommandBarMode) -> Void)?
    /// The window hands the keyboard to the selected page (on the next turn).
    var onPageFocusRequest: (() -> Void)?

    /// A click on a split row's cell: shows the split with that pane focused, and the
    /// keyboard follows it into the page.
    func focusSplitPane(_ id: String) {
        guard !isShuttingDown, models[id] != nil else { return }
        select(id)
        onPageFocusRequest?()
    }

    func requestCommandBar(_ mode: CommandBarMode) {
        guard !isShuttingDown else { return }
        onCommandBarRequest?(mode)
    }

    /// A profile with no tabs: one blank tab, with the command bar open on it when the
    /// user asked for this profile (not when a deleted profile left the window on it).
    func newTabForTyping(requestsCommandBar: Bool = true) {
        guard newTab() != nil, requestsCommandBar else { return }
        requestCommandBar(.editCurrent)
    }

    func select(_ id: String) {
        guard let model = models[id] else { return }
        if id == selectedID, model.isLoaded { return }
        if let previous = selected, previous.id != id {
            previous.touch(now())
        }
        if let closing = closingBackgroundTab, closing.id != id {
            closingBackgroundTab = nil  // the user moved on
        }
        if let pending = pendingPane, pending.besideTabID != id { pendingPane = nil }
        selectedID = id
        if !model.load(in: profile) {
            NSLog("Usun: could not create a browser for %@", model.url)
        }
        model.touch(now())
        // Re-render whoever observes the window when the selected tab changes.
        selectedSink = model.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        if let split = list.split(containing: id) {
            list.setSplitFocus(id: split.id, tabID: id)
            for other in split.layout.tabIDs where other != id {
                models[other]?.load(in: profile)
            }
        }
        onSelectionChange?(model)
        scheduleSave()
    }

    /// ⌘W, the × button, middle-click: asks the page first. The tab leaves the sidebar
    /// once its browser has closed. Tabs that never loaded go at once.
    /// A loaded background tab is selected first (as Chrome does), so a "Leave site?"
    /// dialog appears over it; once it has closed, the previous tab is selected again.
    /// A favorite is unloaded instead, as in Arc: its browser closes the same way, but it
    /// stays in Favorites and loads its saved URL again when selected ("Remove from
    /// Favorites" is what removes it).
    func closeTab(_ id: String) {
        guard let model = models[id] else { return }
        if model.isLoaded, keepsPlaceWhenClosed(id) {
            lastClose = .unloaded(id: id)
        } else if !isFavorite(id), let record = list.tab(id: id) {
            lastClose = .removed(record)
        }
        // Two steps for favorites and pinned tabs, as in Arc: closing a loaded one unloads
        // it (its process ends, it stays in the sidebar); closing it again, unloaded,
        // removes a pinned tab. Favorites are only removed from their context menu.
        guard let tab = model.tab, !tab.isClosed else {
            isFavorite(id) ? unload(model) : remove(model)
            return
        }
        if let previous = selectedID, previous != id {
            select(id)
            closingBackgroundTab = (id: id, returnTo: previous)
        }
        tab.requestClose()
    }

    /// Closes a blank Today tab that isn't shown any more; there is nothing to reopen.
    func closeBlankTab(_ id: String) {
        guard !isShuttingDown, id != selectedID, let tab = list.tab(id: id), tab.section == .today, tab.splitID == nil,
              models[id]?.url == "about:blank" else { return }
        list.remove(id: id)
        dropModels([tab], wasSelected: false)
        scheduleSave()
    }

    /// Whether ⌘Z would take back a close (`lastClose`, and that tab is still as it left).
    var canUndoClose: Bool {
        switch lastClose {
        case .unloaded(let id): return models[id].map { !$0.isLoaded } ?? false
        case .removed(let record): return models[record.id] == nil
        case nil: return false
        }
    }

    /// The user did something else (typed): ⌘Z is the page's or the field's again.
    func forgetUndoClose() {
        lastClose = nil
    }

    /// ⌘Z after a close: an unloaded favorite or pinned tab loads and is selected again; a
    /// removed tab comes back where it was (its section, folder and place), selected.
    func undoClose() {
        guard !isShuttingDown, canUndoClose, let close = lastClose else { return }
        lastClose = nil
        switch close {
        case .unloaded(let id):
            select(id)
        case .removed(let record):
            if closedTabs.tabs.last?.id == record.id { _ = closedTabs.pop() }
            var restored = record
            restored.splitID = nil
            restored.lastActive = now()
            let model = makeModel(restored)
            register(model)
            list.add(restored)
            switch record.section {
            case .pinned:
                if !list.moveTab(id: record.id, toFolder: record.folderID, index: record.position) {
                    list.moveTab(id: record.id, toFolder: nil, index: record.position)
                }
            case .today:
                list.move(id: record.id, to: .today, index: record.position)
            case .favorite, .archived:
                break
            }
            select(record.id)
            scheduleSave()
        }
    }

    /// ⌘⇧T
    func reopenClosedTab() {
        guard !isShuttingDown, var record = closedTabs.pop() else { return }
        record.id = TabRecord.newID()
        record.lastActive = now()
        let model = makeModel(record)
        register(model)
        list.add(record)
        select(model.id)
        scheduleSave()
    }

    /// The command bar's Archive Tab: archives the tab now (as idle archiving does).
    func archiveTab(_ id: String) {
        guard !isShuttingDown, list.contains(id: id) else { return }
        archive([id])
    }

    /// An archived tab chosen in the command bar: a new Today tab with its URL and names,
    /// selected. The main window takes it out of the archive and saves at once; an extra
    /// window (nothing saved) leaves the archive as it is.
    func reopenArchived(_ record: TabRecord) {
        guard !isShuttingDown, record.profileID == profileRecord.id else { return }
        if let store {
            do {
                try store.removeArchivedTab(id: record.id, profileID: profileRecord.id)
            } catch {
                NSLog("Usun: could not take a tab out of the archive: %@", "\(error)")
                return
            }
        }
        var reopened = record
        reopened.id = TabRecord.newID()
        reopened.lastActive = now()
        let model = makeModel(reopened)
        register(model)
        list.add(reopened)
        select(model.id)
        saveNow()
    }

    func selectTab(number: Int) {
        if let tab = list.tab(forShortcut: number) { select(tab.id) }
    }

    func selectNeighbor(offset: Int) {
        guard let id = selectedID, let tab = list.neighbor(of: id, offset: offset) else { return }
        select(tab.id)
    }

    // MARK: Editing

    /// Pin goes to the end of Pinned; unpin goes to the top of Today.
    func togglePin(_ id: String) {
        guard let tab = list.tab(id: id) else { return }
        if tab.section == .pinned {
            list.move(id: id, to: .today, index: 0)
        } else {
            list.drop(.tab(id), at: .endOfPinned)
        }
        scheduleSave()
    }

    /// Drag and drop within the sidebar (`TabList.drop`): beside a row or into a
    /// folder (which opens), into Favorites, or to an end of Pinned or Today.
    func drop(_ item: TabListItem, at target: SidebarDropTarget) {
        guard !isShuttingDown, list.drop(item, at: target) else { return }
        scheduleSave()
    }

    // MARK: Links shared with the other windows

    /// Another window changed Favorites, Pinned or a folder: takes them over
    /// (`TabList.adopting`). A page open here is never closed by it.
    func adopt(_ shared: SharedSidebar) {
        guard !isShuttingDown else { return }
        let next = list.adopting(shared, keepingOpen: Set(models.values.filter(\.isLoaded).map(\.id)))
        guard next != list else { return }
        let removed = list.all.filter { !next.contains(id: $0.id) }
        for record in next.all {
            if let model = models[record.id] {
                model.adopt(record)
            } else {
                register(makeModel(record))
                // Archived here once, pinned again there: it can't be saved as both.
                do {
                    try store?.removeArchivedTab(id: record.id, profileID: profileRecord.id)
                } catch {
                    NSLog("Usun: could not take a tab out of the archive: %@", "\(error)")
                }
            }
        }
        isAdopting = true
        list = next
        isAdopting = false
        if let id = renamingFolderID, next.folder(id: id) == nil { renamingFolderID = nil }
        if let pending = pendingPane, !next.contains(id: pending.besideTabID) { pendingPane = nil }
        if let id = initialSelection, !next.contains(id: id) { initialSelection = next.tab(forShortcut: 1)?.id }
        dropModels(removed, wasSelected: selectedID.map { id in removed.contains { $0.id == id } } ?? false)
        // The shown split may have a new pane.
        if let id = selectedID, let split = list.split(containing: id) {
            for paneID in split.layout.tabIDs { models[paneID]?.load(in: profile) }
        }
        scheduleSave()
    }

    // MARK: Moving a tab to another window

    /// Whether tab `id` can get a window of its own: not a pane of a split, nor the only
    /// Today tab of an extra window, which is that already.
    func canMoveToNewWindow(_ id: String) -> Bool {
        guard !isShuttingDown, models[id] != nil, let tab = list.tab(id: id), tab.splitID == nil else { return false }
        return isSaved || tab.section != .today || list.today.count > 1
    }

    /// The menus' "Move to New Window".
    func requestNewWindow(for id: String) {
        (NSApp.delegate as? AppDelegate)?.moveToNewWindow(id, from: self)
    }

    /// Lets go of tab `id` with its live page, for another window to `receive`. A Today tab
    /// leaves this sidebar; a favorite or pinned tab stays, unloaded, as every window has it.
    func handOver(_ id: String) -> TabViewModel? {
        guard canMoveToNewWindow(id), let model = models[id], let tab = list.tab(id: id) else { return nil }
        let wasSelected = selectedID == id
        let next = wasSelected ? list.selectionAfterRemoving(id: id) : nil
        if pendingPane?.besideTabID == id { pendingPane = nil }
        if closingBackgroundTab?.id == id || closingBackgroundTab?.returnTo == id { closingBackgroundTab = nil }
        lastNewTabRequest[id] = nil
        lastClose = nil
        objectWillChange.send()
        if tab.section == .today {
            if isSaved { model.returnsToMainWindow = true }
            models[id] = nil
            list.remove(id: id)
        } else {
            register(makeModel(model.record))
        }
        if wasSelected {
            selectedID = nil
            selectedSink = nil
            // This window lets go of the page's view before another one takes it.
            onSelectionChange?(nil)
            selectAfterRemoval(next, avoiding: id)
        }
        scheduleSave()
        return model
    }

    /// Takes over a tab another window handed over, and shows it.
    func receive(_ model: TabViewModel) {
        guard !isShuttingDown else { return }
        objectWillChange.send()
        register(model)  // in place of this window's unloaded copy of a favorite or pinned tab
        if !list.contains(id: model.id) { list.add(model.record) }
        select(model.id)
        if model.isInPictureInPicture { model.tab?.exitPictureInPicture() }
    }

    /// Today tabs that were moved out of the main window and are still open here.
    var tabsForMainWindow: [TabRecord] {
        list.all.filter { $0.section == .today && models[$0.id]?.returnsToMainWindow == true }
    }

    /// Adds `records` to Today, not loaded (the main window, as the app quits).
    func takeBack(_ records: [TabRecord]) {
        for record in records where !list.contains(id: record.id) {
            register(makeModel(record))
            list.add(record)
        }
        scheduleSave()
    }

    // MARK: Favorites and folders

    /// "Add to Favorites", or a tab dropped on the grid: the tab goes to the end of Favorites.
    func addToFavorites(_ id: String) {
        guard let tab = list.tab(id: id), tab.section != .favorite, tab.splitID == nil else { return }
        list.move(id: id, to: .favorite, index: list.favorites.count)
        scheduleSave()
    }

    /// "Remove from Favorites": the tab goes to the end of Pinned's top level.
    func removeFromFavorites(_ id: String) {
        guard list.tab(id: id)?.section == .favorite else { return }
        list.moveTab(id: id, toFolder: nil, index: list.items(inFolder: nil).count)
        scheduleSave()
    }

    /// "New Folder": an open folder at the top of Pinned, with its title being edited in
    /// place. With `moving`, that tab goes inside it. Returns the new folder's id (nil if the
    /// window is closing).
    @discardableResult
    func newFolder(moving tabID: String? = nil, title: String = "New Folder") -> String? {
        guard !isShuttingDown else { return nil }
        let folder = FolderRecord(profileID: profileRecord.id, title: title)
        guard list.addFolder(folder) else { return nil }
        if let tabID { list.moveTab(id: tabID, toFolder: folder.id, index: 0) }
        renamingFolderID = folder.id
        scheduleSave()
        return folder.id
    }

    /// Renames a folder; an empty name keeps the old one.
    func renameFolder(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if renamingFolderID == id { renamingFolderID = nil }
        guard !trimmed.isEmpty, list.folder(id: id) != nil else { return }
        list.renameFolder(id: id, to: trimmed)
        scheduleSave()
    }

    /// A click on a folder row opens or closes it; that is saved.
    func toggleFolder(_ id: String) {
        guard list.folder(id: id) != nil else { return }
        Theme.animateFolderToggle { list.toggleFolder(id: id) }
        scheduleSave()
    }

    /// The number of tabs in folder `id`.
    func tabCount(inFolder id: String) -> Int {
        var copy = list
        return copy.removeFolder(id: id).count
    }

    /// The folder's "Delete": an empty folder goes at once; one that holds tabs asks first
    /// (`onConfirmDeleteFolder`), and without a way to ask nothing is deleted.
    func requestDeleteFolder(_ id: String) {
        guard !isShuttingDown, let folder = list.folder(id: id) else { return }
        let count = tabCount(inFolder: id)
        if count == 0 {
            deleteFolder(id)
        } else {
            onConfirmDeleteFolder?(folder, count) { [weak self] in self?.deleteFolder(id) }
        }
    }

    /// Deletes a folder and its tabs, closing those tabs' browsers (⌘⇧T
    /// reopens them one by one).
    func deleteFolder(_ id: String) {
        guard !isShuttingDown, list.folder(id: id) != nil else { return }
        let records = list.all
        let tabIDs = list.removeFolder(id: id)
        if let renaming = renamingFolderID, list.folder(id: renaming) == nil { renamingFolderID = nil }
        let removed = records.filter { tabIDs.contains($0.id) }
        for record in removed {
            closedTabs.push(models[record.id]?.record ?? record)
        }
        dropModels(removed, wasSelected: selectedID.map { tabIDs.contains($0) } ?? false)
        scheduleSave()
    }

    /// The tab menu's "Move to Folder": the tab goes to the end of `folderID`, which opens so
    /// the tab stays in sight (nil: the end of Pinned's top level).
    func moveTab(_ id: String, toFolder folderID: String?) {
        guard list.contains(id: id) else { return }
        if list.drop(.tab(id), at: folderID.map { .row(.folder($0), .into) } ?? .endOfPinned) {
            scheduleSave()
        }
    }

    /// Gives the tab a name; an empty name goes back to the page title.
    func rename(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        models[id]?.update { $0.customTitle = trimmed.isEmpty ? nil : trimmed }
    }

    // MARK: Split view

    /// An empty pane waiting for the command bar's pick (⌘D, ⇧⌘D): beside `besideTabID`.
    struct PendingPane: Equatable {
        let besideTabID: String
        let edge: SplitEdge
    }

    @Published private(set) var pendingPane: PendingPane?

    /// The panes to show: the selected tab's split, or the selected tab alone, plus the
    /// pending pane (`SplitLayout.placeholderID`). Nil when no tab is selected.
    var shownLayout: SplitLayout? {
        guard let id = selectedID else { return nil }
        let layout = list.split(containing: id)?.layout ?? .pane(id)
        guard let pendingPane else { return layout }
        return layout.inserting(SplitLayout.placeholderID, beside: pendingPane.besideTabID, edge: pendingPane.edge) ?? layout
    }

    /// Whether the selected tab can be split: not a favorite, fewer than 4 panes, no pane
    /// already waiting.
    var canSplitSelected: Bool {
        guard !isShuttingDown, pendingPane == nil, let id = selectedID,
              let tab = list.tab(id: id), tab.section != .favorite else { return false }
        return (list.split(containing: id)?.layout.paneCount ?? 1) < SplitLayout.maxPanes
    }

    /// ⌘D (`.right`) or ⇧⌘D (`.bottom`): an empty pane beside the selected tab, and the
    /// command bar to fill it.
    func beginSplit(_ edge: SplitEdge) {
        guard canSplitSelected, onCommandBarRequest != nil, let id = selectedID else { return }
        pendingPane = PendingPane(besideTabID: id, edge: edge)
        requestCommandBar(.pickForPane)
    }

    /// Esc, or the bar closed without a pick: the empty pane goes.
    func cancelPendingPane() {
        pendingPane = nil
    }

    /// An open tab of this profile picked for the empty pane: it moves there, focused.
    func fillPendingPane(withTab tabID: String) {
        guard let pending = pendingPane else { return }
        pendingPane = nil
        guard models[tabID] != nil else { return }
        // If the insert refuses (the beside tab, a favorite, already in this split), the tab is just selected.
        list.insert(tabID, beside: pending.besideTabID, edge: pending.edge)
        select(tabID)
        scheduleSave()
    }

    /// Anything else picked for the empty pane: a new tab with `url` there, focused.
    func fillPendingPane(withURL url: URL) {
        guard let pending = pendingPane else { return }
        pendingPane = nil
        guard let model = newTab(url: url, after: pending.besideTabID, select: false) else { return }
        list.insert(model.id, beside: pending.besideTabID, edge: pending.edge)
        select(model.id)
        scheduleSave()
    }

    /// A link opened in split view: a new tab to the right of the tab it is in, focused.
    func openInSplit(_ url: URL, beside tabID: String) {
        guard canSplitSelected, list.contains(id: tabID),
              let model = newTab(url: url, after: tabID, select: false) else { return }
        list.insert(model.id, beside: tabID, edge: .right)
        select(model.id)
        scheduleSave()
    }

    /// A sidebar tab dropped on a pane's edge (its own pane: that edge of the whole split).
    func dropTab(_ tabID: String, beside paneID: String, edge: SplitEdge) {
        guard !isShuttingDown, list.insert(tabID, beside: paneID, edge: edge)
                || list.movePane(tabID, beside: paneID, edge: edge) else { return }
        select(tabID)
        scheduleSave()
    }

    /// Whether `dropTab` would do anything: a tab joins the pane's split, or a pane of that
    /// split moves in it.
    func canDropTab(_ tabID: String, beside paneID: String, edge: SplitEdge) -> Bool {
        var copy = list
        return copy.insert(tabID, beside: paneID, edge: edge) || copy.movePane(tabID, beside: paneID, edge: edge)
    }

    /// ⌥⌘← / ⌥⌘→: the previous or next pane in reading order.
    func focusPane(offset: Int) {
        guard !isShuttingDown, let id = selectedID, let next = list.split(containing: id)?.layout.neighbor(of: id, offset: offset) else { return }
        select(next)
    }

    /// "Remove from Split": the tab gets its own row right after the split. If it was
    /// shown, its neighbour pane is selected, so the rest of the split stays in view (or,
    /// if the split ended, its last tab).
    func removeFromSplit(_ tabID: String) {
        guard !isShuttingDown, let layout = list.split(containing: tabID)?.layout else { return }
        let neighbor = selectedID == tabID
            ? layout.neighbor(of: tabID, offset: 1) ?? layout.neighbor(of: tabID, offset: -1) : nil
        list.removeFromSplit(tabID)
        if let neighbor, models[neighbor] != nil { select(neighbor) }
        scheduleSave()
    }

    /// "Separate Tabs": the split's tabs become separate rows; the focused one stays selected.
    func separateTabs(_ splitID: String) {
        guard !isShuttingDown else { return }
        list.dissolveSplit(id: splitID)
        scheduleSave()
    }

    /// "Close Split": closes each of its tabs (⇧⌘T reopens them one at a time). If the
    /// split is shown, the row past it is selected first, so the panes' closes never
    /// select one another; a selection elsewhere stays where it is.
    func closeSplit(_ splitID: String) {
        guard !isShuttingDown else { return }
        let tabs = list.tabs(inSplit: splitID)
        if let selectedID, tabs.contains(where: { $0.id == selectedID }),
           let next = list.selectionAfterRemovingSplit(id: splitID), models[next] != nil {
            select(next)
        }
        // Each browser's close callback removes its tab; never-loaded tabs go at once.
        for tab in tabs {
            guard let model = models[tab.id] else { continue }
            if let browser = model.tab, !browser.isClosed {
                browser.requestClose()
            } else {
                remove(model)
            }
        }
    }

    /// The split header's layout buttons: the same panes side by side, stacked or in a grid.
    func arrangeSplit(_ splitID: String, _ arrangement: SplitLayout.Arrangement) {
        guard let layout = list.split(id: splitID)?.layout.arranged(arrangement) else { return }
        resizeSplit(splitID, to: layout)
    }

    /// A divider was dragged or double-clicked.
    func resizeSplit(_ splitID: String, to layout: SplitLayout) {
        guard !isShuttingDown else { return }
        list.setSplitLayout(id: splitID, layout)
        scheduleSave()
    }

    // MARK: History and bookmarks

    /// Whether the tab's page is bookmarked in this profile.
    func isBookmarked(_ id: String) -> Bool {
        guard let bookmarks, let url = models[id]?.url else { return false }
        return (try? bookmarks.isBookmarked(profileID: profileRecord.id, url: url)) ?? false
    }

    /// ⇧⌘B: bookmarks the tab's page, or removes its bookmark (web and file pages only).
    func toggleBookmark(_ id: String) {
        guard let bookmarks, let model = models[id], HistoryStore.isRecorded(model.url) else { return }
        do {
            if try bookmarks.isBookmarked(profileID: profileRecord.id, url: model.url) {
                try bookmarks.remove(profileID: profileRecord.id, url: model.url)
            } else {
                try bookmarks.add(BookmarkRecord(
                    profileID: profileRecord.id, url: model.url, title: model.displayTitle, created: now()
                ))
            }
        } catch {
            NSLog("Usun: could not change the bookmark: %@", "\(error)")
        }
    }

    /// History › Clear History… (after the window asked): forgets this profile's history
    /// and its saved site icons (they would show where it has been), then saves again the
    /// icons of the tabs open in this window, so the sidebar keeps them.
    func clearHistory() {
        do {
            try history?.clear(profileID: profileRecord.id)
        } catch {
            NSLog("Usun: could not clear the history: %@", "\(error)")
            return
        }
        guard let favicons else { return }
        do {
            try favicons.removeProfile(profileRecord.id)
        } catch {
            NSLog("Usun: could not remove the site icons: %@", "\(error)")
        }
        for model in models.values {
            model.saveShownFavicon()
        }
    }

    // MARK: Saving and archiving

    /// Writes the tabs, folders and selection now (on quit, on window close, or 1 s after a change).
    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        guard let store, !isShuttingDown else { return }
        do {
            try store.replaceOpenTabs(profileID: profileRecord.id, with: list.all, folders: list.folders,
                                        splits: list.splits)
            // Not shown yet (prepared in the background): keep the selection it will show.
            try store.setSetting(SettingKey.selectedTab(profileID: profileRecord.id), to: selectionToShow)
        } catch {
            NSLog("Usun: could not save tabs: %@", "\(error)")
        }
    }

    /// Saves, then freezes the session: the window is closing or the app is quitting,
    /// and the browsers closing now must not empty the saved tabs.
    func shutDown() {
        saveNow()
        pendingPane = nil
        isShuttingDown = true
        archiveTimer?.invalidate()
        archiveTimer = nil
        sleepTimer?.invalidate()
        sleepTimer = nil
    }

    /// The profile was deleted: close every tab without saving anything. The state is
    /// dead afterwards.
    func discard() {
        saveWork?.cancel()
        saveWork = nil
        pendingPane = nil
        isShuttingDown = true
        archiveTimer?.invalidate()
        archiveTimer = nil
        sleepTimer?.invalidate()
        sleepTimer = nil
        onSelectionChange = nil
        onPageFocusRequest = nil
        for model in models.values {
            model.onClosed = nil
            model.tab?.close()
        }
    }

    /// Archives idle Today tabs now and every 10 minutes (main window only).
    func startArchiving() {
        // Sleeping tabs: every window, saved or not.
        sleepTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.sleepIdleTabs()
        }
        sleepTimer?.tolerance = 10
        guard store != nil else { return }
        archiveIdleTabs()
        archiveTimer = Timer.scheduledTimer(withTimeInterval: 10 * 60, repeats: true) { [weak self] _ in
            self?.archiveIdleTabs()
        }
    }

    /// Archives the idle Today tabs (`TabArchiver`). The store saves the archive and the
    /// remaining open tabs in one transaction; only if that succeeds do the tabs leave the
    /// sidebar and their browsers get force-closed. If it fails, it logs and changes
    /// nothing, and the next run (10 minutes later) tries again.
    func archiveIdleTabs() {
        guard store != nil, !isShuttingDown else { return }
        archive(TabArchiver.idsToArchive(in: list, selectedID: selectedID, now: now()))
    }

    /// Puts idle tabs to sleep (TabSleeper): their pages close, their rows stay, and
    /// selecting one loads it again. Each candidate is asked first whether it plays sound
    /// (a tab that does stays awake), so this ends half a second later at most; `completion`
    /// is called then. `date` replaces the clock (smoke tests). `interval` replaces the
    /// setting (memory pressure: 5 minutes, or 0 when memory is critical); with neither
    /// (the setting is Never) nothing sleeps.
    func sleepIdleTabs(at date: Date? = nil, interval: TimeInterval? = nil, completion: (() -> Void)? = nil) {
        guard let interval = interval ?? TabSleepSettings.shared.interval else { completion?(); return }
        let candidates = tabsToSleep(at: date, interval: interval, playing: [])
        guard !isShuttingDown, !candidates.isEmpty else { completion?(); return }
        let group = DispatchGroup()
        var playing: Set<String> = []
        for id in candidates {
            guard let tab = models[id]?.tab else { continue }
            group.enter()
            tab.checkPlayingMedia { plays in
                if plays { playing.insert(id) }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            defer { completion?() }
            guard let self, !self.isShuttingDown else { return }
            // Again, now: the selection may have moved to one of them meanwhile.
            for id in self.tabsToSleep(at: date, interval: interval, playing: playing) where candidates.contains(id) {
                self.models[id]?.unload()
            }
        }
    }

    private func tabsToSleep(at date: Date?, interval: TimeInterval, playing: Set<String>) -> [String] {
        let loaded = models.values.filter { $0.isLoaded && !$0.isCrashed }.map(\.id)
        // DevTools open, or a video in the picture-in-picture window (muted too).
        let inspected = models.values.filter { 
            $0.tab?.hasDevTools == true || $0.isInPictureInPicture
                || $0.tab.map(UBDownloads.shared.isDownloading(from:)) == true  // it would end the download
        }.map(\.id)
        let shown = isShownInWindow ? (shownLayout?.tabIDs ?? []) : []
        let notifying = models.values.filter { $0.isLoaded && PermissionController.shared.mayNotify($0) }.map(\.id)
        let awake = playing.union(inspected).union(notifying).union(shown).union(TabSleepSettings.shared.keepAwake)
        return TabSleeper.idsToSleep(in: list, selectedID: isShownInWindow ? selectedID : nil, loaded: Set(loaded),
                                     keepAwake: awake, now: date ?? now(), interval: interval)
    }

    /// "Clear" on the Today divider: archives every Today tab now, the selected one too
    /// (then a pinned tab is selected, or none). Same path as idle archiving. A window
    /// without a store (⌘N) has no archive: there the tabs just close, and ⌘⇧T reopens
    /// them one by one.
    func clearToday() {
        guard !isShuttingDown else { return }
        archive(list.today.flatMap { row in
            row.splitID.map { list.tabs(inSplit: $0).map(\.id) } ?? [row.id]
        })
    }

    /// Moves `ids` to the archive (see archiveIdleTabs) and force-closes their browsers.
    func archive(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        // A link, archived from an extra window: it leaves every window, so it goes to the
        // archive like one of the main window's tabs.
        if store == nil, let sidebars {
            let links = ids.filter { (list.tab(id: $0)?.section ?? .today) != .today }
            if !links.isEmpty, !sidebars.archive(links, profileID: profileRecord.id) { return }
        }
        var remainingList = list
        let records = ids.compactMap { remainingList.remove(id: $0) }
        if let store {
            do {
                // The folders too: ones made since the last save aren't in the store yet.
                try store.archive(records, keepingOpen: remainingList.all, folders: remainingList.folders, splits: remainingList.splits,
                                  profileID: profileRecord.id)
            } catch {
                NSLog("Usun: could not archive tabs: %@", "\(error)")
                return
            }
        } else {
            for record in records {
                closedTabs.push(record)
            }
        }
        let wasSelected = selectedID.map(Set(ids).contains) ?? false
        list = remainingList
        dropModels(records, wasSelected: wasSelected)
        if wasSelected {
            scheduleSave()  // the selection setting
        }
    }

    /// The tabs `records` have left the list: force-closes their browsers and, if one was
    /// selected, selects the first pinned tab (else the first tab).
    private func dropModels(_ records: [TabRecord], wasSelected: Bool) {
        for record in records {
            lastNewTabRequest[record.id] = nil
            if let model = models.removeValue(forKey: record.id) {
                model.onClosed = nil
                model.tab?.close()
            }
        }
        if let closing = closingBackgroundTab, models[closing.id] == nil || models[closing.returnTo] == nil {
            closingBackgroundTab = nil
        }
        if wasSelected {
            selectedID = nil
            selectedSink = nil
            selectAfterRemoval(list.pinned.first?.id)
        }
    }

    // MARK: Private

    private func makeModel(_ record: TabRecord) -> TabViewModel {
        TabViewModel(record: record, favicons: favicons)
    }

    private func register(_ model: TabViewModel) {
        models[model.id] = model
        model.onChange = { [weak self, weak model] in
            guard let self, let model else { return }
            self.list.update(id: model.id) { $0 = model.record }
            self.scheduleSave()
        }
        model.onClosed = { [weak self] model in
            self?.browserDidClose(model)
        }
        model.onWantsPageFocus = { [weak self, weak model] in
            guard let self, let model, self.selectedID == model.id else { return }
            self.onPageFocusRequest?()
        }
        model.onWantsNewTab = { [weak self] model, url, background in
            self?.openRequestedTab(url: url, from: model, background: background)
        }
        model.onWantsNewWindow = { [weak self] _, url in
            guard let self, !self.isShuttingDown else { return }
            (NSApp.delegate as? AppDelegate)?.openWindow(profileID: self.profileRecord.id, url: url)
        }
        model.canSplit = { [weak self, weak model] in
            guard let self, let model else { return false }
            return self.canSplitSelected && self.shownLayout?.contains(model.id) == true
        }
        model.onWantsSplit = { [weak self] model, url in self?.openInSplit(url, beside: model.id) }
        model.onWantsViewSource = { [weak self] model in
            self?.viewSource(of: model.id)
        }
        model.onVisit = { [weak self] _, url in
            guard let self else { return }
            let date = now()
            recordHistory { history, profileID in
                try history.recordVisit(profileID: profileID, url: url, title: "", at: date)
            }
        }
        model.onTitle = { [weak self] _, url, title in
            self?.recordHistory { history, profileID in
                try history.updateTitle(profileID: profileID, url: url, title: title)
            }
        }
    }

    /// A tab committed a page (a visit: its title isn't known yet, CEF still reports the
    /// previous page's for a moment), or the committed page's title changed or finished
    /// loading.
    private func recordHistory(_ write: (HistoryStore, String) throws -> Void) {
        guard let history, !isShuttingDown else { return }
        do {
            try write(history, profileRecord.id)
        } catch {
            NSLog("Usun: could not save history: %@", "\(error)")
        }
    }

    /// A page asked for a new tab: next to it (top of Today for a pinned tab). At most
    /// one per `newTabRequestInterval` per tab, so one click never opens several tabs.
    private func openRequestedTab(url: URL, from opener: TabViewModel, background: Bool) {
        guard !isShuttingDown, models[opener.id] != nil else { return }
        let date = now()
        if let last = lastNewTabRequest[opener.id],
           date.timeIntervalSince(last) < Self.newTabRequestInterval, date >= last {
            NSLog("Usun: ignored a second new-tab request from one tab: %@", url.absoluteString)
            return
        }
        lastNewTabRequest[opener.id] = date
        newTab(url: url, after: opener.id, select: !background)
    }

    private func browserDidClose(_ model: TabViewModel) {
        guard !isShuttingDown, !UBEngine.isQuitting else { return }
        keepsPlaceWhenClosed(model.id) ? unload(model) : remove(model)
    }

    private func isFavorite(_ id: String) -> Bool {
        list.tab(id: id)?.section == .favorite
    }

    /// Favorites and pinned tabs stay in the sidebar, unloaded, when their browser closes.
    private func keepsPlaceWhenClosed(_ id: String) -> Bool {
        let section = list.tab(id: id)?.section
        return section == .favorite || section == .pinned
    }

    /// A favorite's or pinned tab's browser has closed (or it never loaded): it stays in
    /// the sidebar without a browser, and the selection moves on as for a closed tab.
    private func unload(_ model: TabViewModel) {
        guard models[model.id] != nil else { return }
        if pendingPane?.besideTabID == model.id { pendingPane = nil }
        model.unload()
        lastNewTabRequest[model.id] = nil
        guard selectedID == model.id else {
            if closingBackgroundTab?.id == model.id { closingBackgroundTab = nil }
            return
        }
        var next = list.selectionAfterRemoving(id: model.id)
        if let closing = closingBackgroundTab, closing.id == model.id {
            closingBackgroundTab = nil
            if models[closing.returnTo] != nil { next = closing.returnTo }
        }
        selectedID = nil
        selectedSink = nil
        // On the next run-loop turn, as in `remove` (this is usually CEF's close callback).
        DispatchQueue.main.async { [weak self] in
            self?.selectAfterRemoval(next, avoiding: model.id)
        }
        scheduleSave()
    }

    private func remove(_ model: TabViewModel) {
        guard models[model.id] != nil else { return }
        if pendingPane?.besideTabID == model.id { pendingPane = nil }
        let wasSelected = selectedID == model.id
        var next = wasSelected ? list.selectionAfterRemoving(id: model.id) : nil
        if let closing = closingBackgroundTab, closing.id == model.id {
            closingBackgroundTab = nil
            if wasSelected, models[closing.returnTo] != nil { next = closing.returnTo }
        }
        list.remove(id: model.id)
        closedTabs.push(model.record)
        models[model.id] = nil
        lastNewTabRequest[model.id] = nil
        if wasSelected {
            selectedID = nil
            selectedSink = nil
            // Usually called from CEF's close callback (OnBeforeClose): select the next
            // tab, which may create a browser, on the next run-loop turn instead.
            DispatchQueue.main.async { [weak self] in
                self?.selectAfterRemoval(next)
            }
        }
        scheduleSave()
    }

    /// Selects `next` unless the window changed meanwhile: something else got selected,
    /// the window is closing, or `next` is gone too (then the first tab, if any, other
    /// than `avoiding`: an unloaded favorite must not load again at once).
    private func selectAfterRemoval(_ next: String?, avoiding: String? = nil) {
        guard selectedID == nil, !isShuttingDown else { return }
        let usable = { (id: String) in self.models[id] != nil && id != avoiding }
        if let id = next.flatMap({ usable($0) ? $0 : nil }) ?? list.all.first(where: { usable($0.id) })?.id {
            select(id)
        } else {
            onSelectionChange?(nil)
        }
    }

    private func scheduleSave() {
        guard store != nil, !isShuttingDown else { return }
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }
}
