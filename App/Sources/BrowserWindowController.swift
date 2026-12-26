import AppKit
import Combine
import SwiftUI
import UsunCore

/// One browser window: a see-through frame in the shown profile's theme (vibrancy, colour
/// and grain, as in Arc), the sidebar (tabs and profile icons) on the left and the
/// selected tab's panes on the right (its split, or the tab alone), each an opaque rounded
/// card with its page (or the "no tabs" panel). It shows its session's current profile and
/// rebinds on every switch; its appearance (light or dark controls and menus) follows that
/// profile's theme.
final class BrowserWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    let session: WindowSession
    /// How the sidebar moves between profiles (swipe, click, shortcuts).
    let slide: ProfileSlide
    /// The Profile menu, its popovers and the profile name edited in place.
    let profileMenu: ProfileMenuModel
    /// The shown profile's tabs (menu actions act on these).
    var state: WindowState { session.current }

    var onClose: (() -> Void)?
    var onNewProfile: (() -> Void)?
    var onEditProfile: ((String) -> Void)?
    var onDeleteProfile: ((String) -> Void)?
    /// The welcome or import card covers this window (AppDelegate sets it): its menu items
    /// and shortcuts are off, so they can't act on the browser behind the card.
    var isShowingCard = false

    private static let autosaveName = "UsunBrowserWindow"
    private let webContainer = NSView()
    /// The selected tab's panes (its split, or the tab alone), each a card with its page.
    private let splitContent = SplitContentView()
    /// Above the panes during a sidebar tab drag: dropping on a pane's edge splits there.
    private let dropOverlay = DropOverlayView()
    private(set) var defaultBrowserCard: NSHostingView<DefaultBrowserCard>?
    /// Screenshots of the focused pane's page, drawn over the panes.
    private(set) lazy var screenshots = ScreenshotController(container: webContainer)
    /// With no tabs: the start page, whose search and sites open a new tab.
    private let emptyModel = StartPageModel()
    private let emptyPanel: NSHostingView<StartPageView>
    private let revealEdge = EdgeHoverView()
    private let resizeHandle = SidebarResizeHandle()
    /// "Create a Profile" in the sidebar.
    let profileCreator = ProfileCreator()
    /// This window's Library (downloads and media), over the sidebar.
    let library = LibraryModel()
    /// Creates the profile the sidebar's panel describes (name, icon, colour, theme).
    var onCreateProfile: ((_ name: String, _ icon: String, _ color: String, _ theme: ProfileTheme) -> Void)?
    /// Edit Profile's Save: the profile's id and its new name, icon, colour and theme.
    var onSaveProfile: ((_ id: String, _ name: String, _ icon: String, _ color: String, _ theme: ProfileTheme) -> Void)?
    private var widthSink: AnyCancellable?
    private var librarySink: AnyCancellable?
    private var libraryLayerSink: AnyCancellable?
    /// The Library's own view over the sidebar (LibraryLayer); hidden while it's closed.
    private var libraryLayer: NSView?
    /// The width when a drag at the sidebar's edge began.
    private var widthAtDragStart: CGFloat?
    private let sidebarHover = HoverTracker()
    private var sidebarHost: NSHostingView<SessionSidebar>?
    private var sidebarWidth: NSLayoutConstraint?
    private var webLeading: NSLayoutConstraint?
    /// The sidebar's left edge: 0 when shown, minus its width when hidden. It slides; its
    /// width never animates (that laid out every row on every frame).
    private var sidebarLeading: NSLayoutConstraint?
    /// The page card's right edge, and its fixed width while it slides (only one of the
    /// two is active): the page moves instead of resizing every frame.
    private var webTrailing: NSLayoutConstraint?
    private var webSlideWidth: NSLayoutConstraint?
    /// Counts sidebar animations, so only the last one's end puts the page back.
    private var sidebarAnimation = 0
    private var titleSink: AnyCancellable?
    private var layoutSink: AnyCancellable?
    private var sidebarSink: AnyCancellable?
    private var profilesSink: AnyCancellable?
    private weak var boundState: WindowState?
    private var swipeMonitor: Any?
    private var clickMonitor: Any?
    private var undoMonitor: Any?
    private var titlebarMonitor: Any?
    private let swipe = SidebarSwipeTracker()
    private var sidebarRevealedOverPage = false
    private var trafficLightsVisible = true
    private(set) var commandBar: CommandBarController?
    /// A folder deletion asked for while a sheet was attached: it asks once the sheet ends.
    private var pendingFolderConfirmation: NSObjectProtocol?
    /// Automatic picture-in-picture: which tabs the user saw at the last look.
    private var autoPictureInPicture = AutoPictureInPicture()
    private var appActivityObservers: [NSObjectProtocol] = []
    /// Switching desktop (Space): NSWorkspace has its own notification center.
    private var spaceObserver: NSObjectProtocol?

    init(session: WindowSession) {
        self.session = session
        slide = ProfileSlide(session: session)
        profileMenu = ProfileMenuModel(session: session)
        emptyPanel = OverlayHostingView(rootView: StartPageView(model: emptyModel))
        emptyModel.onOpen = { [weak session] url in
            guard let url = URL(string: url) else { return }
            session?.current.newTab(url: url)
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Usun Browser"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // See-through: the frame is vibrancy under the theme colour (ThemeBackground).
        window.isOpaque = false
        window.backgroundColor = .clear
        window.minSize = NSSize(width: 640, height: 400)
        window.isReleasedWhenClosed = false

        super.init(window: window)
        window.delegate = self
        window.contentView = makeContent()
        // Switching to another app (or hiding this one) stops seeing every tab.
        appActivityObservers = [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                                NSApplication.didHideNotification, NSApplication.didUnhideNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: NSApp, queue: .main) { [weak self] _ in
                self?.updatePictureInPicture()
            }
        } + [NotificationCenter.default.addObserver(forName: TabViewModel.wantsToBeShown, object: nil, queue: .main) {
            [weak self] note in
            guard let model = note.object as? TabViewModel else { return }
            self?.backToTab(model)
        }]
        // Switching to another desktop (Space) keeps the app active and the window main:
        // only the Space says the user no longer sees it.
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.updatePictureInPicture()
        }
        setUpSidebarResizing()
        splitContent.startPage = self
        splitContent.historyProvider = self
        emptyModel.provider = self
        splitContent.onResize = { [weak self] layout in
            guard let self else { return }
            // Shows what the list kept: a layout it refused springs back.
            defer { self.layOutPanes() }
            guard let id = self.state.selectedID, let split = self.state.list.split(containing: id) else { return }
            self.state.resizeSplit(split.id, to: layout)
        }
        dropOverlay.frames = { [weak self] in self?.splitContent.frames }
        // Asked of the list, not the shown layout: with 3 panes and an empty pane waiting,
        // the dropped tab takes the empty pane's place (selecting it cancels that).
        dropOverlay.canDrop = { [weak self] tabID, paneID, edge in
            self?.state.canDropTab(tabID, beside: paneID, edge: edge) ?? false
        }
        dropOverlay.onDrop = { [weak self] tabID, paneID, edge in
            self?.state.dropTab(tabID, beside: paneID, edge: edge)
        }
        dropOverlay.canMoveToNewWindow = { [weak self] in self?.state.canMoveToNewWindow($0) ?? false }
        dropOverlay.onMoveToNewWindow = { [weak self] tabID, point in
            guard let self else { return }
            (NSApp.delegate as? AppDelegate)?.moveToNewWindow(tabID, from: self.state, at: point)
        }
        TabDragTracker.shared.observe(self) { [weak self] dragging in
            guard let self else { return }
            self.dropOverlay.isHidden = dragging == nil || dragging !== self.state || self.state.selectedID == nil
        }

        if session.isSaved, SmokeRunner.isConfigured {
            window.center()  // the saved place is the installed app's: tests leave it alone
        } else if session.isSaved {
            // The main window remembers its size and place.
            window.setFrameAutosaveName(Self.autosaveName)
            if !window.setFrameUsingName(Self.autosaveName) { window.center() }
        } else if let key = NSApp.keyWindow {
            // Extra windows cascade from the current one.
            window.setFrameTopLeftPoint(NSPoint(x: key.frame.minX + 24, y: key.frame.maxY - 24))
        } else {
            window.center()
        }

        session.onSwitch = { [weak self] state in self?.bind(state) }
        bind(session.current)
        // A profile's theme can change while it is shown (Edit Profile, the theme editor).
        screenshots.onError = { [weak self] message, detail in self?.showProblem(message, detail: detail) }
        screenshots.onEnd = { [weak self] in self?.focusPageSoon() }
        profilesSink = session.profiles.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.applyAppearance() }
        }
        swipe.isInSwipeArea = { [weak self] event in self?.isInSwipeArea(event) ?? false }
        swipe.onBegan = { [weak self] in self?.slide.swipeBegan() }
        swipe.onChanged = { [weak self] distance in self?.slide.swipeChanged(distance) }
        swipe.onEnded = { [weak self] velocity in self?.slide.swipeEnded(velocity: velocity) }
        swipe.onCancelled = { [weak self] in self?.slide.swipeCancelled() }
        swipeMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.swipe.handle(event) ?? event
        }
        // A click in a pane focuses it. Pages take mouse events themselves, so this
        // watches the click on its way and lets it through to the page.
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, event.window === self.window, self.isOverPanes(event),
                  let id = self.splitContent.pane(atWindowPoint: event.locationInWindow),
                  id != SplitLayout.placeholderID, id != self.state.selectedID else { return event }
            self.state.select(id)
            return event
        }
        // A double-click on the strip above the page does what one on the sidebar's top row
        // does. Seen here first: macOS takes half of that strip for resizing the window.
        titlebarMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, event.window === self.window, event.clickCount == 2,
                  self.doubleClickedFrame(at: event.locationInWindow) else { return event }
            return nil
        }
        // ⌘Z right after closing a tab takes the close back (WindowState.undoClose), before
        // the page or a text field sees it. Any other key hands ⌘Z back to them.
        undoMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let isUndo = flags == .command && event.charactersIgnoringModifiers?.lowercased() == "z"
            if isUndo, self.state.canUndoClose, !(self.window?.firstResponder is NSTextView) {
                self.state.undoClose()
                return nil
            }
            if !isUndo { self.state.forgetUndoClose() }
            return event
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    private func makeContent() -> NSView {
        let root = NSView()
        let background = NSHostingView(rootView: SessionBackground(slide: slide))
        profileMenu.onEdit = { [weak self] id in self?.onEditProfile?(id) }
        profileMenu.onDelete = { [weak self] id in self?.onDeleteProfile?(id) }
        profileMenu.onError = { [weak self] message, detail in self?.showProblem(message, detail: detail) }
        let sidebar = NSHostingView(rootView: SessionSidebar(
            slide: slide,
            profileMenu: profileMenu,
            onNewProfile: { [weak self] in self?.onNewProfile?() },
            creator: profileCreator,
            onCreateProfile: { [weak self] in self?.createProfile() },
            onDeleteEditedProfile: { [weak self] in
                guard let self, let id = self.profileCreator.editingID else { return }
                self.profileCreator.close()
                self.onDeleteProfile?(id)
            },
            library: library
        ))
        sidebar.sizingOptions = []  // the width constraint decides (0 when hidden)
        // The Suggest page runs in the profile the window shows; its links open as tabs.
        library.profile = { [weak self] in self?.state.profile }
        library.suggest.onOpenTab = { [weak self] url in _ = self?.state.newTab(url: url) }
        // The sidebar draws its own top row beside the traffic lights (as in Arc): no
        // title bar inset, so that row is at the top and takes double-clicks and drags.
        sidebar.safeAreaRegions = []
        sidebar.wantsLayer = true
        sidebar.layer?.masksToBounds = true
        sidebarHost = sidebar
        let libraryLayer = NSHostingView(rootView: LibraryLayer(slide: slide, library: library))
        libraryLayer.sizingOptions = []
        libraryLayer.safeAreaRegions = []
        libraryLayer.isHidden = !library.isOpen
        self.libraryLayer = libraryLayer
        sidebarHover.onExit = { [weak self] in self?.hideSidebarOverPage() }
        sidebar.addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: sidebarHover, userInfo: nil
        ))

        revealEdge.onEnter = { [weak self] in self?.revealSidebarOverPage() }
        revealEdge.isHidden = true

        // Each pane is its own opaque card (PaneView); so is the "no tabs" panel.
        emptyPanel.sizingOptions = []  // the constraints below decide
        emptyPanel.wantsLayer = true
        emptyPanel.layer?.cornerRadius = 8
        emptyPanel.layer?.masksToBounds = true

        // Order matters: the sidebar sits above the page so it can slide out over it.
        // Sidebar slides are Core Animation moves of these layers.
        root.wantsLayer = true
        webContainer.wantsLayer = true
        for view in [background, webContainer, sidebar, libraryLayer, resizeHandle, revealEdge] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        splitContent.frame = webContainer.bounds
        splitContent.autoresizingMask = [.width, .height]
        webContainer.addSubview(splitContent)
        for panel in [emptyPanel as NSView] {
            panel.translatesAutoresizingMaskIntoConstraints = false
            panel.isHidden = true
            webContainer.addSubview(panel)
            NSLayoutConstraint.activate([
                panel.leadingAnchor.constraint(equalTo: webContainer.leadingAnchor),
                panel.trailingAnchor.constraint(equalTo: webContainer.trailingAnchor),
                panel.topAnchor.constraint(equalTo: webContainer.topAnchor),
                panel.bottomAnchor.constraint(equalTo: webContainer.bottomAnchor),
            ])
        }
        // Above the panes and the panels; shown only while a sidebar tab is dragged.
        dropOverlay.frame = webContainer.bounds
        dropOverlay.autoresizingMask = [.width, .height]
        dropOverlay.isHidden = true
        webContainer.addSubview(dropOverlay)

        let inset = Theme.contentInset
        let shownWidth = SidebarWidthSetting.shared.width
        let width = sidebar.widthAnchor.constraint(equalToConstant: shownWidth)
        // The page starts after the sidebar; with the sidebar hidden it keeps the inset.
        let leading = webContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: shownWidth)
        let sidebarLeading = sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor)
        let trailing = webContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -inset)
        sidebarWidth = width
        webLeading = leading
        self.sidebarLeading = sidebarLeading
        webTrailing = trailing
        webSlideWidth = webContainer.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            background.topAnchor.constraint(equalTo: root.topAnchor),
            background.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            sidebarLeading,
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            width,

            // The Library covers the sidebar's panel: below its top row, inside its insets.
            libraryLayer.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: inset),
            libraryLayer.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -inset),
            libraryLayer.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: Theme.titlebarRowHeight),
            libraryLayer.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -inset),

            // The sidebar's right edge, over the gap before the page card.
            resizeHandle.centerXAnchor.constraint(equalTo: sidebar.trailingAnchor),
            resizeHandle.topAnchor.constraint(equalTo: root.topAnchor, constant: Theme.titlebarRowHeight),
            resizeHandle.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            resizeHandle.widthAnchor.constraint(equalToConstant: 8),

            revealEdge.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            revealEdge.topAnchor.constraint(equalTo: root.topAnchor),
            revealEdge.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            revealEdge.widthAnchor.constraint(equalToConstant: 6),

            leading,
            trailing,
            webContainer.topAnchor.constraint(equalTo: root.topAnchor, constant: inset),
            webContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -inset),
        ])
        return root
    }

    /// Shows `state`'s tabs: its selected tab now, and every later selection change.
    private func bind(_ state: WindowState) {
        commandBar?.close()  // a profile switch closes it
        if let old = boundState, old !== state {
            old.onSelectionChange = nil
            old.onCommandBarRequest = nil
            old.onPageFocusRequest = nil
            old.onConfirmDeleteFolder = nil
        }
        boundState = state
        applyAppearance()
        state.onSelectionChange = { [weak self] model in self?.show(model) }
        state.onCommandBarRequest = { [weak self] mode in self?.showCommandBar(mode) }
        state.onPageFocusRequest = { [weak self] in self?.focusPageSoon() }
        state.onConfirmDeleteFolder = { [weak self] folder, count, delete in
            self?.confirmDeleteFolder(folder, tabCount: count, delete: delete)
        }
        sidebarSink = state.$sidebarVisible.dropFirst().removeDuplicates().sink { [weak self] visible in
            self?.setSidebar(visible: visible)
        }
        // The panes follow the list (splits made, resized, ended) and the empty pane.
        // @Published sends before the change, so the read waits for the next turn. The
        // current values are skipped: show() below lays them out.
        layoutSink = state.$list.dropFirst().map { _ in () }
            .merge(with: state.$pendingPane.dropFirst().map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.layOutPanes() }
        show(state.selected)
    }

    /// Shows the selected tab with its split (if any) and the empty pane (if any).
    private func show(_ model: TabViewModel?) {
        // The selection changed; a bar still picking for a waiting empty pane stays open.
        if commandBar?.model.mode != .pickForPane || state.pendingPane == nil { commandBar?.close() }
        layOutPanes()
        emptyPanel.isHidden = model != nil
        if model == nil { emptyModel.refresh() }
        // The window title (Window menu, Mission Control) follows the tab's title. Set only
        // when it changes: each set updates the Window menu and accessibility (~1 ms).
        titleSink = nil
        if model == nil { setWindowTitle("") }
        titleSink = model?.$record.map(\.displayTitle).removeDuplicates().sink { [weak self] title in
            self?.setWindowTitle(title)
        }
    }

    private func setWindowTitle(_ title: String) {
        let shown = title.isEmpty ? "Usun Browser" : title
        if window?.title != shown { window?.title = shown }
    }

    private func layOutPanes() {
        let state = self.state
        // Another tab, or the same page elsewhere: a capture under way is not of it.
        screenshots.shownPageChanged(to: state.selected)
        splitContent.show(layout: state.shownLayout, focusedID: state.selectedID) { state.model($0) }
        updatePictureInPicture()
    }

    // MARK: Automatic picture-in-picture

    /// Whether the user can see this window's tabs: the app active (a smoke run never is),
    /// the window on screen and not minimised, on the desktop (Space) shown, not wholly
    /// covered by other windows, and no other browser window main. Not "this window main":
    /// back on the desktop, macOS often makes the floating picture-in-picture window main,
    /// and the tab must still count as seen then.
    private var isInFront: Bool {
        guard let window, window.isVisible, !window.isMiniaturized else { return false }
        if SmokeRunner.isConfigured { return true }
        let otherBrowserIsMain = NSApp.mainWindow.map {
            $0 !== window && $0.windowController is BrowserWindowController
        } ?? false
        return NSApp.isActive && !NSApp.isHidden && !otherBrowserIsMain
            && window.isOnActiveSpace && window.occlusionState.contains(.visible)
    }

    /// Looks at what the user sees now: a tab no longer seen sends its playing video to
    /// picture-in-picture, a tab seen again brings its video back (AutoPictureInPicture).
    /// After every change of the shown panes, of Profile, of the window's or app's focus.
    func updatePictureInPicture() {
        let shown = Set(state.shownLayout?.tabIDs ?? []).subtracting([SplitLayout.placeholderID])
        let change = autoPictureInPicture.update(
            seeing: AutoPictureInPicture.seenTabs(shown: shown, windowInFront: isInFront),
            enabled: PictureInPictureSettings.shared.isEnabled)
        if !change.leaving.isEmpty || !change.returning.isEmpty {
            NSLog("Usun: picture-in-picture: leaving %@, returning %@ (in front: %d)",
                  change.leaving.sorted().description, change.returning.sorted().description, isInFront)
        }
        for id in change.leaving { anyModel(id)?.tab?.enterPictureInPicture() }
        for id in change.returning { anyModel(id)?.tab?.exitPictureInPicture() }
    }

    /// The profile holding `model` in this window, if it is one of this window's tabs.
    private func profileID(holding model: TabViewModel) -> String? {
        session.states.first { $0.value.model(model.id) === model }?.key
    }

    /// Brings the user to a tab of this window: the window in front (on its own screen and
    /// Space, out of the Dock if minimised), its Profile shown and the tab selected.
    func showTab(_ tabID: String, profileID: String) {
        guard let window, let target = session.states[profileID] else { return }
        // Under the welcome or import card the tab and Profile stay as they are (the
        // picture-in-picture window stays open): the window only comes forward.
        if !isShowingCard {
            if session.current.profileRecord.id != profileID {
                profileCreator.close()
                slide.show(profileID)
            }
            target.select(tabID)
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// "Back to tab" in the picture-in-picture window: unless the user already sees the
    /// tab, go to it.
    private func backToTab(_ model: TabViewModel) {
        guard let profileID = profileID(holding: model), !autoPictureInPicture.seen.contains(model.id) else { return }
        showTab(model.id, profileID: profileID)
    }

    /// A notification of this tab was clicked: go to it. False if another window has it.
    func showNotifyingTab(_ model: TabViewModel) -> Bool {
        guard let profileID = profileID(holding: model) else { return false }
        showTab(model.id, profileID: profileID)
        return true
    }

    /// A tab of any profile this window holds (a Profile switch leaves the old one's tabs).
    private func anyModel(_ id: String) -> TabViewModel? {
        session.states.values.lazy.compactMap { $0.model(id) }.first
    }

    /// The window's frame above the page card, but for the corner (a resize handle).
    private func isOverTopStrip(_ point: NSPoint) -> Bool {
        guard let window, !window.styleMask.contains(.fullScreen), window.attachedSheet == nil else { return false }
        let page = webContainer.convert(webContainer.bounds, to: nil)
        // The hidden sidebar, slid out over the page, has its own top row.
        let left = sidebarRevealedOverPage ? max(page.minX, SidebarWidthSetting.shared.width) : page.minX
        return point.y >= page.maxY && point.x >= left && point.x < page.maxX - 8
    }

    /// A double-click at `point` (window coordinates): on the strip above the page it
    /// resizes the window; false anywhere else.
    func doubleClickedFrame(at point: NSPoint) -> Bool {
        guard let window, isOverTopStrip(point) else { return false }
        TitlebarDoubleClick.perform(on: window)
        return true
    }

    /// Whether a click lands on the panes themselves, not on something above them (the
    /// sidebar slid out over the page).
    private func isOverPanes(_ event: NSEvent) -> Bool {
        guard let content = window?.contentView else { return false }
        let point = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        return content.hitTest(point)?.isDescendant(of: splitContent) ?? false
    }

    /// Light or dark controls, menus and alerts, as the shown profile's theme draws its
    /// text: `.aqua` under dark text, `.darkAqua` under light text. Usually that is the
    /// theme's appearance; a colour too mid-toned for it switches the text, and then the
    /// controls follow the text.
    private func applyAppearance() {
        let name: NSAppearance.Name = session.currentProfile.palette.hasLightText ? .darkAqua : .aqua
        if window?.appearance?.name != name {
            window?.appearance = NSAppearance(named: name)
        }
    }

    // MARK: Sidebar

    /// The sidebar's width: the Library's while it is open (wider, as in Arc).
    private var shownSidebarWidth: CGFloat {
        let setting = SidebarWidthSetting.shared
        return shownSidebarWidth(width: setting.width, libraryWidth: setting.libraryWidth)
    }

    private func shownSidebarWidth(width: CGFloat, libraryWidth: CGFloat) -> CGFloat {
        guard library.isOpen else { return width }
        return CGFloat(SidebarWidth.library(sidebar: Double(width), saved: Double(libraryWidth)))
    }

    /// Dragging the sidebar's edge (as in Arc); double-click puts back the standard width.
    /// Every window follows the one width.
    private func setUpSidebarResizing() {
        resizeHandle.onDrag = { [weak self] delta in
            guard let self else { return }
            let start = self.widthAtDragStart ?? self.shownSidebarWidth
            self.widthAtDragStart = start
            // While the Library is open the drag sets the Library's width.
            if self.library.isOpen {
                SidebarWidthSetting.shared.previewLibrary(start + delta)
            } else {
                SidebarWidthSetting.shared.preview(start + delta)
            }
        }
        resizeHandle.onEnd = { [weak self] in
            guard let self else { return }
            self.widthAtDragStart = nil
            if self.library.isOpen { SidebarWidthSetting.shared.saveLibrary() } else { SidebarWidthSetting.shared.save() }
        }
        resizeHandle.onReset = { [weak self] in
            if self?.library.isOpen == true { SidebarWidthSetting.shared.resetLibrary() } else { SidebarWidthSetting.shared.reset() }
        }
        let setting = SidebarWidthSetting.shared
        // At once, from the published values (the setting still holds the old ones here):
        // waiting a run-loop turn laid the window out twice at each step of a drag, the
        // sidebar at the new width and then the page (bench-resize).
        widthSink = setting.$width.combineLatest(setting.$libraryWidth).dropFirst()
            .sink { [weak self] width, libraryWidth in
                guard let self else { return }
                self.applySidebarWidth(self.shownSidebarWidth(width: width, libraryWidth: libraryWidth))
            }
        // Shown as it opens; hidden once its closing slide has ended (it would take clicks).
        libraryLayerSink = library.$isOpen.removeDuplicates().sink { [weak self] open in
            guard let self else { return }
            if open {
                self.libraryLayer?.isHidden = false
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                    guard let self, !self.library.isOpen else { return }
                    self.libraryLayer?.isHidden = true
                }
            }
        }
        librarySink = library.$isOpen.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.applySidebarWidth(self.shownSidebarWidth, animated: true)
            }
    }

    /// The Library opening or closing: the sidebar takes its new width at once and the page
    /// slides to its new edge, above the sidebar meanwhile, as a Core Animation move of its
    /// layer (on the GPU). Chromium resizes the page once (at the end when it narrows, at
    /// once when it widens), not every frame: animating the constraints resized the page and
    /// laid out the whole Library each frame (80 ms frames, bench-library).
    private func applySidebarWidth(_ width: CGFloat, animated: Bool) {
        guard animated, state.sidebarVisible, let root = window?.contentView,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else { return applySidebarWidth(width) }
        root.layoutSubtreeIfNeeded()
        let pageFrom = Self.shownX(of: webContainer)
        let pageWidth = webContainer.frame.width
        let narrowing = width > (sidebarWidth?.constant ?? width)
        sidebarAnimation += 1
        let animation = sidebarAnimation
        sidebarWidth?.constant = width
        webLeading?.constant = width
        if narrowing {
            // Until the slide ends the page keeps its width, its right part past the edge.
            webTrailing?.isActive = false
            webSlideWidth?.constant = pageWidth
            webSlideWidth?.isActive = true
        }
        root.layoutSubtreeIfNeeded()
        webContainer.layer?.zPosition = 1
        let duration = Self.libraryWidthDuration
        Self.slide(webContainer, from: pageFrom, duration: duration)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, animation == self.sidebarAnimation else { return }
            self.webContainer.layer?.zPosition = 0
            guard self.state.sidebarVisible else { return }
            self.webSlideWidth?.isActive = false
            self.webTrailing?.isActive = true
        }
    }

    static let libraryWidthDuration: CFTimeInterval = 0.28

    private func applySidebarWidth(_ width: CGFloat) {
        // Hidden or slid out over the page: the drag handle is hidden, so only a change
        // from another window lands here; it applies when the sidebar shows again.
        sidebarWidth?.constant = width
        if state.sidebarVisible {
            webLeading?.constant = width
        } else if !sidebarRevealedOverPage {
            sidebarLeading?.constant = -width
        }
    }

    private func setSidebar(visible: Bool) {
        // The Library lives in the sidebar: hiding the sidebar closes it.
        if !visible, library.isOpen { library.close() }
        sidebarRevealedOverPage = false
        revealEdge.isHidden = visible
        resizeHandle.isHidden = !visible
        setTrafficLights(visible: visible)
        guard let root = window?.contentView, let sidebar = sidebarHost else { return }
        setSidebarOpaque(!visible)
        let inset = Theme.contentInset
        let width = shownSidebarWidth
        let duration = Self.sidebarSlideDuration
        // Where both are on screen now (mid-slide too), before the jump to the end.
        root.layoutSubtreeIfNeeded()
        let sidebarFrom = Self.shownX(of: sidebar)
        let pageFrom = Self.shownX(of: webContainer)

        // The end layout at once, without animation. Showing, the page keeps the width of
        // a page without the sidebar until the slide ends (its right part past the window
        // edge), so Chromium resizes it once, after the slide; hiding, it resizes once now.
        sidebarAnimation += 1
        let animation = sidebarAnimation
        sidebarLeading?.constant = visible ? 0 : -width
        webLeading?.constant = visible ? width : inset
        if visible {
            webTrailing?.isActive = false
            webSlideWidth?.constant = root.bounds.width - 2 * inset
            webSlideWidth?.isActive = true
        } else {
            webSlideWidth?.isActive = false
            webTrailing?.isActive = true
        }
        root.layoutSubtreeIfNeeded()

        // The slide itself runs in Core Animation (the window server, on the GPU), not on
        // the main thread that Chromium shares: a busy page can't make it stutter.
        Self.slide(sidebar, from: sidebarFrom, duration: duration)
        Self.slide(webContainer, from: pageFrom, duration: duration)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, animation == self.sidebarAnimation, self.state.sidebarVisible else { return }
            self.webSlideWidth?.isActive = false
            self.webTrailing?.isActive = true
        }
    }

    /// The pointer reached the left edge while the sidebar is hidden: slide it out over
    /// the page (the page doesn't move).
    private func revealSidebarOverPage() {
        guard !state.sidebarVisible, !sidebarRevealedOverPage else { return }
        sidebarRevealedOverPage = true
        setTrafficLights(visible: true)
        moveSidebarOverPage(to: 0)
    }

    /// For development pictures (USUN_SNAPSHOT_REVEAL): the slid-out sidebar.
    func revealSidebarForTesting(switchingProfile: Bool) {
        state.sidebarVisible = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if switchingProfile, let made = try? self.slide.session.profiles.create(
                name: "Reveal Two", icon: "🌙", color: "#e0a040",
                theme: ProfileTheme(appearance: .dark, intensity: 0.5, grain: 0.3)) {
                self.switchProfile(to: made.id)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.revealSidebarOverPage() }
        }
    }

    /// The pointer left the slid-out sidebar: slide it back.
    private func hideSidebarOverPage() {
        guard sidebarRevealedOverPage, !state.sidebarVisible else { return }
        sidebarRevealedOverPage = false
        setTrafficLights(visible: false)
        moveSidebarOverPage(to: -shownSidebarWidth)
    }

    private func moveSidebarOverPage(to leading: CGFloat) {
        guard let root = window?.contentView, let sidebar = sidebarHost else { return }
        root.layoutSubtreeIfNeeded()
        let from = Self.shownX(of: sidebar)
        sidebarLeading?.constant = leading
        root.layoutSubtreeIfNeeded()
        Self.slide(sidebar, from: from, duration: Self.sidebarPeekDuration)
    }

    /// For the smoke run: the sidebar's and the page's edges once a slide has ended.
    var sidebarLayoutForTesting: (sidebarX: CGFloat, pageX: CGFloat, pageRight: CGFloat, windowWidth: CGFloat) {
        let root = window?.contentView
        root?.layoutSubtreeIfNeeded()
        return (sidebarHost?.frame.minX ?? .nan, webContainer.frame.minX, webContainer.frame.maxX,
                root?.bounds.width ?? .nan)
    }

    /// Hiding and showing the sidebar (⌘S), and sliding it out over the page at the left edge.
    static let sidebarSlideDuration: CFTimeInterval = 0.35
    static let sidebarPeekDuration: CFTimeInterval = 0.28

    /// Hidden, the sidebar draws its own opaque backdrop, for sliding out over the page.
    private func setSidebarOpaque(_ opaque: Bool) {
        guard let sidebar = sidebarHost, sidebar.rootView.opaque != opaque else { return }
        sidebar.rootView.opaque = opaque
    }

    /// The view's left edge as shown, counting a slide still running.
    private static func shownX(of view: NSView) -> CGFloat {
        let shift = view.layer?.presentation()?.value(forKeyPath: "transform.translation.x") as? CGFloat ?? 0
        return view.frame.minX + shift
    }

    /// Slides `view` from `x` to where it now is, as a Core Animation move of its layer.
    private static func slide(_ view: NSView, from x: CGFloat, duration: CFTimeInterval) {
        guard let layer = view.layer else { return }
        let offset = x - view.frame.minX
        layer.removeAnimation(forKey: "usun.slide")
        guard abs(offset) > 0.5 else { return }
        let move = CABasicAnimation(keyPath: "transform.translation.x")
        move.fromValue = offset
        move.toValue = 0
        move.duration = duration
        // Soft at both ends: starts gently, glides, settles slowly (as in Arc).
        move.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
        layer.add(move, forKey: "usun.slide")
    }

    /// The close, minimise and zoom buttons belong to the sidebar's top row (as in Arc):
    /// they fade out with a hidden sidebar and come back when it shows or slides out.
    /// In full screen macOS shows them in its own bar, so they are left alone.
    private func setTrafficLights(visible: Bool) {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap { window.standardWindowButton($0) }
        trafficLightsVisible = visible
        // Faded out they are hidden too, so an unseen close button can't be clicked.
        if visible { buttons.forEach { $0.isHidden = false } }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = visible ? 0.3 : 0.18
            buttons.forEach { $0.animator().alphaValue = visible ? 1 : 0 }
        } completionHandler: { [weak self] in
            guard let self, !self.trafficLightsVisible else { return }
            buttons.forEach { $0.isHidden = true }
        }
    }

    // MARK: Profiles

    /// Slides the sidebar to `id`'s tabs and shows them (click, shortcuts, new profile).
    /// Opens "Create a Profile" in the sidebar (showing the sidebar if it is hidden).
    func beginCreatingProfile() {
        profileCreator.open(existing: session.profiles.profiles)
        if !state.sidebarVisible { state.sidebarVisible = true }
        window?.makeKey()
    }

    /// Opens "Edit Profile" in the sidebar: the Create a Profile panel, filled in.
    func beginEditingProfile(_ record: ProfileRecord) {
        library.close()
        profileCreator.open(editing: record, canDelete: session.profiles.profiles.count > 1)
        if !state.sidebarVisible { state.sidebarVisible = true }
        window?.makeKey()
    }

    private func createProfile() {
        let creator = profileCreator
        guard !creator.trimmedName.isEmpty else { return }
        creator.close()
        if let id = creator.editingID {
            onSaveProfile?(id, creator.trimmedName, creator.icon, creator.color, creator.theme)
        } else {
            onCreateProfile?(creator.trimmedName, creator.icon, creator.color, creator.theme)
        }
    }

    func switchProfile(to id: String) {
        slide.show(id)
    }

    /// A two-finger swipe that begins here switches profile (SidebarSwipeTracker): over
    /// the visible sidebar, but not over views that scroll sideways themselves (the
    /// address field, the row of profile icons).
    private func isInSwipeArea(_ event: NSEvent) -> Bool {
        guard event.window === window, let sidebarHost, sidebarHost.frame.width > 0,
              !profileCreator.isOpen else { return false }
        let point = sidebarHost.convert(event.locationInWindow, from: nil)
        guard sidebarHost.bounds.contains(point) else { return false }
        // SwiftUI frames are measured from the top-left.
        let swiftUIPoint = CGPoint(x: point.x, y: sidebarHost.isFlipped ? point.y : sidebarHost.bounds.height - point.y)
        return !slide.swipeExclusions.contains { $0.contains(swiftUIPoint) }
    }

    // MARK: Command bar

    /// ⌘T (`.newTab`), ⌘L (`.editCurrent`: the selected tab; with none, like ⌘T), or
    /// ⌘D/⇧⌘D's `.pickForPane` (what the waiting empty pane shows).
    func showCommandBar(_ mode: CommandBarMode) {
        guard let window, window.attachedSheet == nil, !isShowingCard, !state.isShuttingDown else {
            if mode == .pickForPane { state.cancelPendingPane() }
            return
        }
        // ⌘L on a blank tab: its start page's search field takes the keyboard instead.
        if mode == .editCurrent, let selected = state.selected, splitContent.focusStartPage(selected.id, nudge: true) {
            commandBar?.close()
            return
        }
        // A pick bar's pane was set just before this call (beginSplit): the old bar closing
        // here must not take it away.
        if mode == .pickForPane { commandBar?.onClose = nil }
        commandBar?.close()
        commandBar = nil
        // The bar belongs to this profile's state, even if the window switches profile later.
        let barState = state
        // At launch the bar can be asked for before the app is active; activating it later
        // would take the keyboard from the panel and close it (windowDidResignKey).
        // A smoke run never activates (it stays in the background).
        if !NSApp.isActive, !SmokeRunner.isConfigured { NSApp.activate(ignoringOtherApps: true) }
        let isPick = mode == .pickForPane
        let editing = mode == .editCurrent ? state.selected : nil
        let model = CommandBarModel(session: session, mode: editing == nil && mode == .editCurrent ? .newTab : mode,
                                   editing: editing,
                                   excludedTabIDs: isPick ? splitTabIDs(beside: state.pendingPane?.besideTabID, in: state) : [],
                                   commands: isPick ? [] : availableCommands())
        let bar = CommandBarController(model: model, parent: window)
        model.onChoose = { [weak self, weak model] item in
            guard let self, let model else { return }
            self.choose(item, mode: model.mode, editedTabID: model.editedTabID)
        }
        bar.onClose = { [weak self, weak bar] in
            if let self, self.commandBar === bar { self.commandBar = nil }
            // Closed without a pick (Esc, a click elsewhere, ⌘T): the empty pane goes. After
            // a pick the pane is filled already, and this does nothing.
            if isPick { barState.cancelPendingPane() }
        }
        commandBar = bar
        bar.show()
    }

    /// The tabs the pane picker leaves out: the tab an empty pane is beside and, if it is
    /// in a split, every tab of that split (they are in it already).
    private func splitTabIDs(beside tabID: String?, in state: WindowState) -> Set<String> {
        guard let tabID else { return [] }
        return Set(state.list.split(containing: tabID)?.layout.tabIDs ?? [tabID])
    }

    private func availableCommands() -> [CommandBarCommand] {
        var commands = session.isIncognito ? [] : [
            CommandBarCommand(id: CommandBarCommandID.newProfile, title: "New Profile",
                              keywords: ["create", "add"], shortcut: "⌥⌘N"),
        ]
        commands += [
            CommandBarCommand(id: CommandBarCommandID.newIncognitoWindow, title: "New Incognito Window",
                              keywords: ["private", "secret"], shortcut: "⇧⌘N"),
            CommandBarCommand(id: CommandBarCommandID.toggleSidebar,
                              title: state.sidebarVisible ? "Hide Sidebar" : "Show Sidebar",
                              keywords: ["sidebar", "toggle"], shortcut: "⌘S"),
        ]
        if let selected = state.selected {
            if selected.url != "about:blank" {
                commands.append(CommandBarCommand(id: CommandBarCommandID.copyURL, title: "Copy URL",
                                                  keywords: ["link", "address"]))
            }
            if !session.isIncognito, HistoryStore.isRecorded(selected.url) {
                commands.append(CommandBarCommand(
                    id: CommandBarCommandID.bookmark,
                    title: state.isBookmarked(selected.id) ? "Remove Bookmark" : "Bookmark This Page",
                    keywords: ["bookmark", "star", "save"], shortcut: "⇧⌘B"
                ))
            }
            commands.append(CommandBarCommand(id: CommandBarCommandID.archiveTab, title: "Archive Tab",
                                              keywords: ["close"]))
            if state.canSplitSelected {
                commands.append(CommandBarCommand(id: CommandBarCommandID.splitRight, title: "Split Right",
                                                  keywords: ["split", "side"], shortcut: "⌘D"))
                commands.append(CommandBarCommand(id: CommandBarCommandID.splitDown, title: "Split Down",
                                                  keywords: ["split", "stack"], shortcut: "⇧⌘D"))
            }
            if state.list.split(containing: selected.id) != nil {
                commands.append(CommandBarCommand(id: CommandBarCommandID.separateTabs, title: "Separate Tabs",
                                                  keywords: ["split", "unsplit"]))
            }
        }
        if let site = selectedSite {
            commands.append(CommandBarCommand(id: CommandBarCommandID.siteBlocking, title: siteBlockingTitle(site),
                                              keywords: ["ads", "trackers", "block", "allow"]))
        }
        if !session.isIncognito {
            commands.append(CommandBarCommand(id: CommandBarCommandID.clearHistory, title: "Clear History…",
                                              keywords: ["delete", "forget", "erase"]))
        }
        return commands
    }

    private func choose(_ item: CommandBarItem, mode: CommandBarMode, editedTabID: String?) {
        if mode == .pickForPane {
            pick(item)
            commandBar?.close()
            return
        }
        commandBar?.close()
        switch item {
        case .command(let command):
            run(command.id)
        case .openTab(let record):
            showTab(record)
        case .archivedTab(let record):
            state.reopenArchived(record)
            focusPageSoon()
        case .bookmark(let bookmark):
            open(bookmark.url, mode: mode, editedTabID: editedTabID)
        case .history(let entry):
            open(entry.url, mode: mode, editedTabID: editedTabID)
        case .go(let url), .search(_, let url):
            open(url.absoluteString, mode: mode, editedTabID: editedTabID)
        }
    }

    /// What the empty pane shows: a tab of this profile moves there; anything else opens
    /// in a new tab there (a favorite, an archived tab or another profile's tab: its address).
    private func pick(_ item: CommandBarItem) {
        let url: URL?
        switch item {
        case .openTab(let record) where record.profileID == state.profileRecord.id
            && state.model(record.id) != nil && state.list.tab(id: record.id)?.section != .favorite:
            state.fillPendingPane(withTab: record.id)
            focusPageSoon()
            return
        case .openTab(let record), .archivedTab(let record):
            url = URL(string: record.url)
        case .bookmark(let bookmark):
            url = URL(string: bookmark.url)
        case .history(let entry):
            url = URL(string: entry.url)
        case .go(let address), .search(_, let address):
            url = address
        case .command:
            url = nil
        }
        guard let url, !ExternalLinks.shared.openChosen(url, window: window) else {
            state.cancelPendingPane()
            return
        }
        state.fillPendingPane(withURL: url)
        focusPageSoon()
    }

    /// A tab chosen in the command bar. Another profile's tab: the window cross-fades to
    /// that profile first, then selects it (or opens its URL if this window hasn't got it).
    /// A tab of this profile that closed while the bar was open does nothing.
    private func showTab(_ record: TabRecord) {
        if record.profileID != state.profileRecord.id {
            var switched = false
            withAnimation(Theme.crossFade) { switched = session.switchTo(record.profileID, showing: record) }
            if switched { focusPageSoon() }
            return
        }
        // It closed while the bar was open: nothing to show.
        guard state.model(record.id) != nil else { return }
        state.select(record.id)
        focusPageSoon()
    }

    /// Loads `address` in the edited tab (⌘L) or a new tab (⌘T). Another
    /// app's link (mailto:, zoommtg:) opens there instead.
    private func open(_ address: String, mode: CommandBarMode, editedTabID: String?) {
        guard let url = URL(string: address) else { return }
        if ExternalLinks.shared.openChosen(url, window: window) { return }
        if mode == .editCurrent, let id = editedTabID, let tab = state.model(id)?.tab, !tab.isClosed {
            tab.loadURL(url.absoluteString)
        } else {
            state.newTab(url: url)
        }
        focusPageSoon()
    }

    private func run(_ commandID: String) {
        switch commandID {
        case CommandBarCommandID.newProfile:
            onNewProfile?()
        case CommandBarCommandID.newIncognitoWindow:
            (NSApp.delegate as? AppDelegate)?.openIncognitoWindow()
        case CommandBarCommandID.toggleSidebar:
            state.sidebarVisible.toggle()
        case CommandBarCommandID.copyURL:
            guard let shown = state.selected?.url else { return }
            let url = InternalPage(url: shown)?.url ?? shown
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url, forType: .string)
        case CommandBarCommandID.archiveTab:
            if let id = state.selectedID { state.archiveTab(id) }
        case CommandBarCommandID.bookmark:
            if let id = state.selectedID { state.toggleBookmark(id) }
        case CommandBarCommandID.clearHistory:
            confirmClearHistory()
        case CommandBarCommandID.siteBlocking:
            usunToggleSiteBlocking(nil)
        // choose() has closed this bar already; opening the pick bar on the next turn keeps
        // it clear of anything still finishing with the old one (defensive).
        case CommandBarCommandID.splitRight:
            DispatchQueue.main.async { [weak self] in self?.state.beginSplit(.right) }
        case CommandBarCommandID.splitDown:
            DispatchQueue.main.async { [weak self] in self?.state.beginSplit(.bottom) }
        case CommandBarCommandID.separateTabs:
            usunSeparateTabs(nil)
        default:
            break
        }
    }

    /// After the bar has let go of the keyboard, hand it to the page.
    private func focusPageSoon() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let selected = self.state.selected else { return }
            // A blank tab's keyboard goes to its start page's search field, not the empty
            // page; a History tab's to its search.
            if self.splitContent.focusOverlay(selected.id) { return }
            selected.tab?.focusPage()
        }
    }

    // MARK: Menu actions (reached through the responder chain)

    @objc func usunNewTab(_ sender: Any?) { showCommandBar(.newTab) }
    @objc func usunOpenLocation(_ sender: Any?) { showCommandBar(.editCurrent) }
    @objc func usunReopenClosedTab(_ sender: Any?) { state.reopenClosedTab() }
    @objc func usunNextTab(_ sender: Any?) { state.selectNeighbor(offset: 1) }
    @objc func usunPreviousTab(_ sender: Any?) { state.selectNeighbor(offset: -1) }
    /// ⌘F: the find bar over the focused page; on the History page, its search field.
    @objc func usunFind(_ sender: Any?) {
        guard let tab = state.selected else { return }
        if tab.canFind { tab.find.open() } else { _ = splitContent.focusOverlay(tab.id) }
    }
    @objc func usunFindNext(_ sender: Any?) { state.selected?.find.step(forward: true) }
    @objc func usunFindPrevious(_ sender: Any?) { state.selected?.find.step(forward: false) }
    @objc func usunMoveTabToNewWindow(_ sender: Any?) { state.selectedID.map(state.requestNewWindow(for:)) }
    @objc func usunToggleSidebar(_ sender: Any?) { state.sidebarVisible.toggle() }
    @objc func usunSplitRight(_ sender: Any?) { state.beginSplit(.right) }
    @objc func usunSplitDown(_ sender: Any?) { state.beginSplit(.bottom) }
    /// ⌥⌘← / ⌥⌘→: the ring moves, and the keyboard with it.
    @objc func usunFocusPreviousPane(_ sender: Any?) {
        state.focusPane(offset: -1)
        focusPageSoon()
    }
    @objc func usunFocusNextPane(_ sender: Any?) {
        state.focusPane(offset: 1)
        focusPageSoon()
    }
    @objc func usunSeparateTabs(_ sender: Any?) {
        if let id = state.selectedID, let split = state.list.split(containing: id) { state.separateTabs(split.id) }
    }
    @objc func usunGoBack(_ sender: Any?) { state.selected?.tab?.goBack() }
    @objc func usunGoForward(_ sender: Any?) { state.selected?.tab?.goForward() }
    @objc func usunReload(_ sender: Any?) { state.selected?.tab?.reload() }
    @objc func usunZoomIn(_ sender: Any?) { state.selected?.tab?.zoom(.zoomIn) }
    @objc func usunZoomOut(_ sender: Any?) { state.selected?.tab?.zoom(.zoomOut) }
    @objc func usunResetZoom(_ sender: Any?) { state.selected?.tab?.zoom(.resetZoom) }

    /// "Make Usun your default browser?" in the corner of the content area.
    func showDefaultBrowserCard() {
        guard defaultBrowserCard == nil else { return }
        let card = NSHostingView(rootView: DefaultBrowserCard { [weak self] in
            self?.defaultBrowserCard?.removeFromSuperview()
            self?.defaultBrowserCard = nil
        })
        card.appearance = NSAppearance(named: .darkAqua)
        card.translatesAutoresizingMaskIntoConstraints = false
        webContainer.addSubview(card)
        NSLayoutConstraint.activate([
            card.trailingAnchor.constraint(equalTo: webContainer.trailingAnchor, constant: -16),
            card.bottomAnchor.constraint(equalTo: webContainer.bottomAnchor, constant: -16),
        ])
        defaultBrowserCard = card
    }

    /// ⇧⌘2: freezes the focused pane's page to capture an area, what shows or all of it;
    /// again: cancels.
    @objc func usunCapturePage(_ sender: Any?) {
        if screenshots.isCapturing { return screenshots.cancel() }
        guard let model = state.selected else { return }
        commandBar?.close()
        screenshots.start(model)
    }

    @objc func usunCaptureFullPage(_ sender: Any?) {
        guard let model = state.selected else { return }
        screenshots.cancel()
        commandBar?.close()
        screenshots.start(model, mode: .fullPage)
    }

    /// ⌥⌘I: opens DevTools for the selected tab, or closes them if they are open.
    @objc func usunToggleDevTools(_ sender: Any?) {
        guard let tab = state.selected?.tab else { return }
        if tab.hasDevTools {
            tab.closeDevTools()
        } else {
            tab.showDevTools()
        }
    }

    /// View > Developer > Dock to Right / Bottom / Left, Open in Separate Window (the
    /// item's tag is a DevToolsDock index): moves open DevTools there and opens them there
    /// from now on.
    @objc func usunDockDevTools(_ sender: NSMenuItem) {
        guard DevToolsDock.allCases.indices.contains(sender.tag) else { return }
        let dock = DevToolsDock.allCases[sender.tag]
        DevToolsSettings.shared.choose(dock)
        state.selected?.tab?.moveDevTools(to: dock.engineDock)
    }

    /// ⌥⇧⌘D: open DevTools go between the last docked side and a separate window.
    @objc func usunToggleDevToolsDock(_ sender: Any?) {
        guard let tab = state.selected?.tab, tab.hasDevTools else { return }
        Self.toggleDock(of: tab)
    }

    static func toggleDock(of tab: UBTab) {
        let dock = DevToolsSettings.shared.layout.toggled(from: DevToolsDock(tab.devToolsDock))
        DevToolsSettings.shared.choose(dock)
        tab.moveDevTools(to: dock.engineDock)
    }

    /// The checkmark of a Dock item: where the selected tab's DevTools are, or where they
    /// would open.
    static func validateDockItem(_ item: NSMenuItem, tab: UBTab?) {
        let current = tab.flatMap { $0.hasDevTools ? DevToolsDock($0.devToolsDock) : nil }
            ?? DevToolsSettings.shared.layout.dock
        item.state = DevToolsDock.allCases.firstIndex(of: current) == item.tag ? .on : .off
    }

    /// ⌥⌘U: the selected page's source in a new tab.
    @objc func usunViewSource(_ sender: Any?) {
        if let id = state.selectedID { state.viewSource(of: id) }
    }

    /// ⇧⌘B: bookmarks the selected page, or removes its bookmark.
    @objc func usunToggleBookmark(_ sender: Any?) {
        if let id = state.selectedID { state.toggleBookmark(id) }
    }

    /// The selected page's site key, if it has one (http/https pages) and blocking is on.
    private var selectedSite: String? {
        state.selected.flatMap { ContentBlockingSettings.shared.model.isEnabled ? ContentBlocking.siteKey(forURL: $0.url) : nil }
    }

    /// The menu item's and command's title for `site`.
    private func siteBlockingTitle(_ site: String) -> String {
        ContentBlockingSettings.shared.isAllowed(site: site) ? "Block Ads on \(site)" : "Allow Ads on \(site)"
    }

    /// "Allow Ads on <site>" / "Block Ads on <site>": then reloads the page so it shows.
    @objc func usunToggleSiteBlocking(_ sender: Any?) {
        guard let site = selectedSite else { return }
        let settings = ContentBlockingSettings.shared
        settings.setAllowed(!settings.isAllowed(site: site), site: site)
        state.selected?.tab?.reload()
    }

    /// History › Clear History…: asks, then forgets the shown profile's history.
    @objc func usunClearHistory(_ sender: Any?) {
        confirmClearHistory()
    }

    /// The History page over a tab (smoke tests).
    func historyPage(for tabID: String) -> HistoryPageModel? { splitContent.historyPage(tabID) }

    /// History › Show Full History (⌘Y): this Profile's History tab, opened if needed.
    @objc func usunShowHistory(_ sender: Any?) {
        guard !isShowingCard, !session.isIncognito else { return }
        if let open = state.list.all.first(where: { InternalPage(url: $0.url) == .history }) {
            state.select(open.id)
        } else if let url = URL(string: InternalPage.history.url) {
            state.newTab(url: url)
        }
        // Once its pane shows the page: the keyboard to its search.
        guard let id = state.selectedID else { return }
        DispatchQueue.main.async { [weak self] in _ = self?.splitContent.focusOverlay(id) }
    }

    func confirmClearHistory() {
        guard let window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Clear the history of “\(session.currentProfile.name)”?"
        alert.informativeText = "The pages you visited in this profile will no longer be suggested. "
            + "Open and archived tabs, bookmarks and site data stay."
        let clear = alert.addButton(withTitle: "Clear History")
        clear.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        let state = self.state
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            state.clearHistory()
            self?.splitContent.reloadHistoryPages()
        }
    }

    /// Something the user changed couldn't be saved: an alert on the window.
    func showProblem(_ message: String, detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        if let window, window.attachedSheet == nil {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    /// A folder that holds tabs: asks on the window before deleting it with its tabs. With
    /// a sheet already on the window, it asks once that sheet ends (the latest request only).
    func confirmDeleteFolder(_ folder: FolderRecord, tabCount: Int, delete: @escaping () -> Void) {
        guard let window else { return }
        if window.attachedSheet != nil {
            cancelPendingFolderConfirmation()
            pendingFolderConfirmation = NotificationCenter.default.addObserver(
                forName: NSWindow.didEndSheetNotification, object: window, queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                self.cancelPendingFolderConfirmation()
                // Once the ending sheet has gone; if another is there by then, it waits again.
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.state.isShuttingDown else { return }
                    self.confirmDeleteFolder(folder, tabCount: tabCount, delete: delete)
                }
            }
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        let title = folder.title.isEmpty ? "Untitled" : folder.title
        alert.messageText = tabCount == 1
            ? "Delete “\(title)” and its tab?"
            : "Delete “\(title)” and its \(tabCount) tabs?"
        alert.informativeText = "The tabs in it close. ⇧⌘T reopens them one by one."
        let button = alert.addButton(withTitle: "Delete")
        button.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { delete() }
        }
    }

    private func cancelPendingFolderConfirmation() {
        if let pendingFolderConfirmation { NotificationCenter.default.removeObserver(pendingFolderConfirmation) }
        pendingFolderConfirmation = nil
    }

    @objc func usunSelectTabNumber(_ sender: NSMenuItem) {
        state.selectTab(number: sender.tag)
    }

    /// ⌘W closes the selected tab; with no tabs left it closes the window.
    @objc func usunCloseTab(_ sender: Any?) {
        if let id = state.selectedID {
            state.closeTab(id)
        } else {
            window?.performClose(sender)
        }
    }

    /// ⇧⌘J: opens the Library on Downloads (showing the sidebar if it is hidden), or closes it.
    @objc func usunToggleLibrary(_ sender: Any?) {
        if library.isOpen {
            library.close()
        } else {
            profileCreator.close()
            library.open(.downloads)
            revealSidebarOverPage()
        }
    }

    @objc func usunNextProfile(_ sender: Any?) {
        if let id = session.profileID(offset: 1) { switchProfile(to: id) }
    }

    @objc func usunPreviousProfile(_ sender: Any?) {
        if let id = session.profileID(offset: -1) { switchProfile(to: id) }
    }

    @objc func usunSelectProfileNumber(_ sender: NSMenuItem) {
        let profiles = session.profiles.profiles
        guard (1...profiles.count).contains(sender.tag) else { return }
        switchProfile(to: profiles[sender.tag - 1].id)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        // Every item that reaches this controller acts on its window.
        if isShowingCard { return false }
        let tab = state.selected
        switch item.action {
        // An incognito window has no history, bookmarks or Profiles.
        case #selector(usunShowHistory(_:)), #selector(usunClearHistory(_:)), #selector(usunToggleBookmark(_:)),
             #selector(usunSelectProfileNumber(_:)):
            if session.isIncognito { return false }
        default: break
        }
        switch item.action {
        case #selector(usunGoBack(_:)):
            return tab?.canGoBack ?? false
        case #selector(usunGoForward(_:)):
            return tab?.canGoForward ?? false
        case #selector(usunReload(_:)):
            return tab?.isLoaded ?? false
        case #selector(usunZoomIn(_:)):
            return tab?.tab?.canZoom(.zoomIn) ?? false
        case #selector(usunZoomOut(_:)):
            return tab?.tab?.canZoom(.zoomOut) ?? false
        case #selector(usunResetZoom(_:)):
            return tab?.tab?.canZoom(.resetZoom) ?? false
        case #selector(usunCapturePage(_:)), #selector(usunCaptureFullPage(_:)):
            return tab.map(ScreenshotController.canCapture) ?? false
        case #selector(usunToggleDevTools(_:)):
            item.state = tab?.tab?.hasDevTools == true ? .on : .off
            return tab?.tab.map { !$0.isClosed } ?? false
        case #selector(usunDockDevTools(_:)):
            Self.validateDockItem(item, tab: tab?.tab)
            return true
        case #selector(usunToggleDevToolsDock(_:)):
            return tab?.tab?.hasDevTools ?? false
        case #selector(usunViewSource(_:)):
            return tab.flatMap { AddressResolver.viewSourceURL(for: $0.url) } != nil
        case #selector(usunReopenClosedTab(_:)):
            return state.canReopenClosedTab
        case #selector(usunFind(_:)):
            return tab.map { $0.canFind || InternalPage(url: $0.url) == .history } ?? false
        case #selector(usunFindNext(_:)), #selector(usunFindPrevious(_:)):
            return tab.map { $0.canFind && !$0.find.query.isEmpty } ?? false
        case #selector(usunMoveTabToNewWindow(_:)):
            return state.selectedID.map(state.canMoveToNewWindow) ?? false
        case #selector(usunNextTab(_:)), #selector(usunPreviousTab(_:)):
            return state.list.slots.count > 1
        case #selector(usunSelectTabNumber(_:)):
            return state.list.tab(forShortcut: item.tag) != nil
        case #selector(usunSplitRight(_:)), #selector(usunSplitDown(_:)):
            return state.canSplitSelected && window?.attachedSheet == nil
        case #selector(usunFocusPreviousPane(_:)), #selector(usunFocusNextPane(_:)), #selector(usunSeparateTabs(_:)):
            return state.selectedID.flatMap { state.list.split(containing: $0) } != nil
        case #selector(usunToggleSidebar(_:)):
            item.title = state.sidebarVisible ? "Hide Sidebar" : "Show Sidebar"
            return true
        case #selector(usunNextProfile(_:)), #selector(usunPreviousProfile(_:)):
            return session.profiles.profiles.count > 1
        case #selector(usunSelectProfileNumber(_:)):
            return item.tag <= session.profiles.profiles.count
        case #selector(usunToggleBookmark(_:)):
            item.title = state.selectedID.map(state.isBookmarked) == true ? "Remove Bookmark" : "Bookmark This Page"
            return tab.map { HistoryStore.isRecorded($0.url) } ?? false
        case #selector(usunClearHistory(_:)):
            return window?.attachedSheet == nil
        case #selector(usunToggleSiteBlocking(_:)):
            guard let site = selectedSite else {
                item.title = "Allow Ads on This Site"
                return false
            }
            item.title = siteBlockingTitle(site)
            return true
        default:
            return true
        }
    }

    // MARK: NSWindowDelegate

    // Full screen shows the window buttons in macOS's own bar: show them there; back in
    // a window they follow the sidebar again.
    func windowWillEnterFullScreen(_ notification: Notification) {
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window?.standardWindowButton(type)?.isHidden = false
            window?.standardWindowButton(type)?.alphaValue = 1
        }
        trafficLightsVisible = true
        sidebarHost?.rootView.hasTrafficLights = false
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) { sidebarHost?.rootView.hasTrafficLights = true }
    func windowWillExitFullScreen(_ notification: Notification) { sidebarHost?.rootView.hasTrafficLights = true }
    func windowDidFailToExitFullScreen(_ window: NSWindow) { sidebarHost?.rootView.hasTrafficLights = false }

    func windowDidExitFullScreen(_ notification: Notification) {
        setTrafficLights(visible: state.sidebarVisible || sidebarRevealedOverPage)
    }

    func windowDidBecomeMain(_ notification: Notification) { updatePictureInPicture() }
    func windowDidResignMain(_ notification: Notification) { updatePictureInPicture() }
    func windowDidMiniaturize(_ notification: Notification) { updatePictureInPicture() }
    func windowDidDeminiaturize(_ notification: Notification) { updatePictureInPicture() }
    func windowDidChangeOcclusionState(_ notification: Notification) { updatePictureInPicture() }

    /// An incognito window's downloads end with it and leave nothing to retry: ask first.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard session.isIncognito, !SmokeRunner.isConfigured else { return true }
        let running = session.allModels.filter { $0.tab.map(UBDownloads.shared.isDownloading(from:)) == true }
        guard !running.isEmpty else { return true }
        let alert = NSAlert()
        alert.messageText = "This incognito window is still downloading"
        alert.informativeText = "Closing it cancels its downloads."
        alert.addButton(withTitle: "Close and Cancel Downloads")
        alert.addButton(withTitle: "Keep Downloading")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func windowWillClose(_ notification: Notification) {
        appActivityObservers.forEach(NotificationCenter.default.removeObserver)
        appActivityObservers = []
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        spaceObserver = nil
        TabDragTracker.shared.remove(self)
        commandBar?.close()
        screenshots.cancel()
        profileMenu.commitOpenThemeEditor()
        cancelPendingFolderConfirmation()
        if let swipeMonitor {
            NSEvent.removeMonitor(swipeMonitor)
            self.swipeMonitor = nil
        }
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
        if let titlebarMonitor {
            NSEvent.removeMonitor(titlebarMonitor)
            self.titlebarMonitor = nil
        }
        if let undoMonitor {
            NSEvent.removeMonitor(undoMonitor)
            self.undoMonitor = nil
        }
        library.suggest.close()  // its page holds the profile's context too
        // Save first: the browsers closing below must not change the saved tabs.
        session.shutDown()
        for model in session.allModels {
            model.tab?.close()
        }
        // Let AppKit finish closing before the owner drops this controller.
        DispatchQueue.main.async { [weak self] in
            self?.onClose?()
        }
    }
}

/// A thin strip at the window's left edge. When the sidebar is hidden, the pointer
/// touching it slides the sidebar out. It never takes clicks from the page.
final class EdgeHoverView: NSView {
    var onEnter: (() -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        addTrackingArea(NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        onEnter?()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

/// Owner of the sidebar's tracking area: tells when the pointer leaves the sidebar.
final class HoverTracker: NSObject {
    var onExit: (() -> Void)?

    // Explicit selectors: on a plain NSObject, `@objc func mouseEntered(with:)` would be
    // `mouseEnteredWith:`, and AppKit's `mouseEntered:` would raise "unrecognized selector".
    @objc(mouseEntered:) func mouseEntered(with event: NSEvent) {}

    @objc(mouseExited:) func mouseExited(with event: NSEvent) {
        onExit?()
    }
}

// MARK: Start page

extension BrowserWindowController: HistoryPageProvider {
    func historyEntries(before: HistoryEntry?, limit: Int) -> [HistoryEntry] {
        (try? state.history?.entries(profileID: state.profileRecord.id, before: before, limit: limit)) ?? []
    }

    func historySearch(_ query: String, limit: Int) -> [HistoryEntry] {
        (try? state.history?.search(profileID: state.profileRecord.id, query: query, limit: limit)) ?? []
    }

    func historyIcon(forURL url: String) -> NSImage? {
        state.savedIcon(forURL: url)
    }

    func deleteHistory(ids: [Int64]) {
        do {
            try state.history?.delete(profileID: state.profileRecord.id, ids: ids)
        } catch {
            NSLog("Usun: could not delete history: %@", "\(error)")
        }
    }

    func clearHistory(since date: Date?) {
        guard let date else { return confirmClearHistory() }
        do {
            try state.history?.delete(profileID: state.profileRecord.id, since: date)
        } catch {
            NSLog("Usun: could not clear history: %@", "\(error)")
        }
    }
}

extension BrowserWindowController: StartPageProvider {
    var startPageIsIncognito: Bool { session.isIncognito }
    func startPageSites() -> [StartPageSite] { state.startPageSites() }
    /// No commands here, and the search comes first unless something starts with the text:
    /// a blank tab is mostly for searching.
    func startPageResults(for query: String, completes: Bool) -> [CommandBarItem] {
        CommandBarModel.results(for: query, in: session, excludedTabIDs: state.selectedID.map { [$0] } ?? [],
                                commands: [], completes: completes, searchFirst: true)
    }

    func startPageLabel(for item: CommandBarItem) -> CommandBarRowLabel {
        CommandBarModel.label(for: item, in: session)
    }

    func startPageCompletion(of query: String, for item: CommandBarItem, fillsIn: Bool) -> SearchCompletion {
        CommandBarModel.completion(of: query, for: item, fillsIn: fillsIn, in: session)
    }

    func startPageChose(_ item: CommandBarItem, tabID: String?) {
        let blankState = state
        choose(item, mode: tabID == nil ? .newTab : .editCurrent, editedTabID: tabID)
        // Went to another tab: the blank one it was picked from has done its job.
        guard case .openTab = item, let tabID, blankState.selectedID != tabID || state !== blankState else { return }
        blankState.closeBlankTab(tabID)
    }
}
