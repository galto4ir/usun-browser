import AppKit
import Combine
import UsunCore

/// The tabs of one window: their sidebar order (`list`), the live TabViewModels and the
/// selection. The main window (`store` set) saves itself 1 s after each change and
/// archives idle Today tabs; extra windows (⌘N) have no store and are not restored.
final class WindowState: ObservableObject {
    let profileRecord: ProfileRecord
    let profile: UBProfileContext
    let resolver: AddressResolver
    private let store: BrowserStore?
    private let now: () -> Date

    @Published private(set) var list: TabList
    @Published private(set) var selectedID: String?
    /// Incremented to ask the sidebar to focus the address field (⌘T, ⌘L).
    @Published private(set) var addressFocusRequest = 0
    @Published var sidebarVisible = true

    private(set) var models: [String: TabViewModel] = [:]
    private var closedTabs = ClosedTabStack()
    private var initialSelection: String?
    private var selectedSink: AnyCancellable?
    private var saveWork: DispatchWorkItem?
    private var archiveTimer: Timer?
    /// Set once the window is closing or the app is quitting: browsers closing after
    /// that must not change the saved session.
    private(set) var isShuttingDown = false

    /// The selected tab changed (nil: no tabs left); the window shows its view.
    var onSelectionChange: ((TabViewModel?) -> Void)?

    init(
        profileRecord: ProfileRecord,
        profile: UBProfileContext,
        store: BrowserStore?,
        resolver: AddressResolver,
        restoredTabs: [TabRecord] = [],
        selectedID: String? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.profileRecord = profileRecord
        self.profile = profile
        self.store = store
        self.resolver = resolver
        self.now = now
        let list = TabList(restoredTabs)
        self.list = list
        initialSelection = selectedID.flatMap { list.contains(id: $0) ? $0 : nil } ?? list.all.first?.id
        for record in list.all {
            register(TabViewModel(record: record))
        }
    }

    var selected: TabViewModel? { selectedID.flatMap { models[$0] } }
    var canReopenClosedTab: Bool { !closedTabs.isEmpty }
    /// True for the main window, whose tabs are saved and restored.
    var isSaved: Bool { store != nil }

    func model(_ id: String) -> TabViewModel? { models[id] }

    /// Shows the restored selection. Call once the window is ready to display it.
    func showInitialTab() {
        if let id = initialSelection, models[id] != nil {
            select(id)
        } else {
            onSelectionChange?(nil)
        }
        initialSelection = nil
    }

    // MARK: Opening, selecting, closing

    @discardableResult
    func newTab(url: URL? = nil, after afterID: String? = nil, select shouldSelect: Bool = true) -> TabViewModel {
        let date = now()
        let record = TabRecord(
            profileID: profileRecord.id, url: url?.absoluteString ?? "about:blank",
            lastActive: date, created: date
        )
        let model = TabViewModel(record: record)
        register(model)
        list.add(record, after: afterID)
        if shouldSelect {
            select(model.id)
        } else {
            model.load(in: profile, hidden: true)
        }
        scheduleSave()
        return model
    }

    /// ⌘T: a blank tab with the address field focused.
    func newTabForTyping() {
        newTab()
        focusAddressField()
    }

    func focusAddressField() {
        addressFocusRequest += 1
    }

    func select(_ id: String) {
        guard let model = models[id] else { return }
        if id == selectedID, model.isLoaded { return }
        if let previous = selected, previous.id != id {
            previous.tab?.setHidden(true)
            previous.touch(now())
        }
        selectedID = id
        if !model.load(in: profile, hidden: false) {
            NSLog("Usun: could not create a browser for %@", model.url)
        }
        model.tab?.setHidden(false)
        model.touch(now())
        // Re-render whoever observes the window when the selected tab changes.
        selectedSink = model.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        onSelectionChange?(model)
        scheduleSave()
    }

    /// ⌘W, the × button, middle-click: asks the page first. The tab leaves the sidebar
    /// once its browser has closed. Tabs that never loaded go at once.
    func closeTab(_ id: String) {
        guard let model = models[id] else { return }
        if let tab = model.tab, !tab.isClosed {
            tab.requestClose()
        } else {
            remove(model)
        }
    }

    /// ⌘⇧T
    func reopenClosedTab() {
        guard var record = closedTabs.pop() else { return }
        record.id = TabRecord.newID()
        record.lastActive = now()
        let model = TabViewModel(record: record)
        register(model)
        list.add(record)
        select(model.id)
        scheduleSave()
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
            list.move(id: id, to: .pinned, index: list.pinned.count)
        }
        scheduleSave()
    }

    /// Drag and drop onto a tab: `id` takes `targetID`'s place (in its section).
    func moveTab(_ id: String, before targetID: String) {
        guard id != targetID, let source = list.tab(id: id), let target = list.tab(id: targetID) else { return }
        let sameSectionAbove = source.section == target.section && source.position < target.position
        list.move(id: id, to: target.section, index: sameSectionAbove ? target.position - 1 : target.position)
        scheduleSave()
    }

    /// Drag and drop below the last tab of a section.
    func moveTab(_ id: String, toEndOf section: TabSection) {
        guard let source = list.tab(id: id) else { return }
        let count = section == .pinned ? list.pinned.count : list.today.count
        list.move(id: id, to: section, index: source.section == section ? count - 1 : count)
        scheduleSave()
    }

    /// Gives the tab a name; an empty name goes back to the page title.
    func rename(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        models[id]?.update { $0.customTitle = trimmed.isEmpty ? nil : trimmed }
    }

    // MARK: Saving and archiving

    /// Writes the tabs and selection now (on quit, on window close, or 1 s after a change).
    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        guard let store, !isShuttingDown else { return }
        do {
            try store.replaceOpenTabs(profileID: profileRecord.id, with: list.all)
            try store.setSetting(SettingKey.selectedTab(profileID: profileRecord.id), to: selectedID)
        } catch {
            NSLog("Usun: could not save tabs: %@", "\(error)")
        }
    }

    /// Saves, then freezes the session: the window is closing or the app is quitting,
    /// and the browsers closing now must not empty the saved tabs.
    func shutDown() {
        saveNow()
        isShuttingDown = true
        archiveTimer?.invalidate()
        archiveTimer = nil
    }

    /// Archives idle Today tabs now and every 10 minutes (main window only).
    func startArchiving() {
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
        guard let store, !isShuttingDown else { return }
        let ids = TabArchiver.idsToArchive(in: list, selectedID: selectedID, now: now())
        guard !ids.isEmpty else { return }
        var remainingList = list
        let records = ids.compactMap { remainingList.remove(id: $0) }
        do {
            try store.archive(records, keepingOpen: remainingList.all, profileID: profileRecord.id)
        } catch {
            NSLog("Usun: could not archive idle tabs: %@", "\(error)")
            return
        }
        list = remainingList
        for record in records {
            if let model = models.removeValue(forKey: record.id) {
                model.onClosed = nil
                model.tab?.close()
            }
        }
    }

    // MARK: Private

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
        model.onWantsNewTab = { [weak self] model, url, background in
            self?.newTab(url: url, after: model.id, select: !background)
        }
    }

    private func browserDidClose(_ model: TabViewModel) {
        guard !isShuttingDown, !UBEngine.isQuitting else { return }
        remove(model)
    }

    private func remove(_ model: TabViewModel) {
        guard models[model.id] != nil else { return }
        let wasSelected = selectedID == model.id
        let next = wasSelected ? list.selectionAfterRemoving(id: model.id) : nil
        list.remove(id: model.id)
        closedTabs.push(model.record)
        models[model.id] = nil
        if wasSelected {
            selectedID = nil
            selectedSink = nil
            if let next {
                select(next)
            } else {
                onSelectionChange?(nil)
            }
        }
        scheduleSave()
    }

    private func scheduleSave() {
        guard store != nil, !isShuttingDown else { return }
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }
}
