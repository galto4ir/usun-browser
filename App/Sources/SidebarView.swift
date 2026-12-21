import SwiftUI
import UniformTypeIdentifiers
import UsunCore

/// A profile's sidebar, laid out as in Arc: the address pill, the favorites grid, the
/// small profile label row, Pinned (tabs and folders), a divider, New Tab, then Today.
struct SidebarView: View, Equatable {
    @ObservedObject var state: WindowState
    /// The shown profile (its current name, icon and theme).
    let profile: ProfileRecord
    /// The Profile menu (label row, empty area) and its popovers.
    let profileMenu: ProfileMenuModel

    @State private var renamingID: String?
    /// Where a drag over the sidebar would drop, for the insertion line or folder outline.
    @State private var dropHint: DropHint?
    @Namespace private var selectionPill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selected: TabViewModel? { state.selected }

    /// The same window state, profile and menu: nothing to draw again. SessionSidebar
    /// builds every held Profile's sidebar at each step of a resize or swipe; comparing the
    /// inputs (`.equatable()`) keeps their rows from being computed again each time, which
    /// made dragging the sidebar's edge stutter with several Profiles (bench-resize). The
    /// state's own changes still update the view.
    static func == (lhs: SidebarView, rhs: SidebarView) -> Bool {
        lhs.state === rhs.state && lhs.profile == rhs.profile && lhs.profileMenu === rhs.profileMenu
    }

    /// New rows slide in from the left and fade in; closed rows fade out while the rows
    /// below move up into their place. With Reduce Motion: fades only.
    private var rowTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(insertion: .opacity.combined(with: .offset(x: -14)), removal: .opacity)
    }

    /// The shown tab can join Favorites (it is not one yet).
    /// The shown tab can join Favorites: it isn't one yet and has a page (a blank tab's
    /// slot opens the New Tab bar instead).
    private var canFavoriteSelected: Bool {
        guard let selected = state.selected, !selected.url.isEmpty, selected.url != "about:blank" else {
            return false
        }
        return !state.list.favorites.contains { $0.id == selected.id }
    }

    private func addFavorite() {
        if canFavoriteSelected, let id = state.selectedID {
            withAnimation(Theme.spring) { state.addToFavorites(id) }
        } else {
            state.requestCommandBar(.newTab)
        }
    }

    var body: some View {
        let pinnedRows = PinnedRow.rows(state.list.pinnedTree, selectedID: state.selectedID.map(state.list.rowID(of:)))
        VStack(alignment: .leading, spacing: 10) {
            AddressPill(url: selected?.url ?? "", blockedCount: selected?.blockedCount ?? 0) { state.requestCommandBar(.editCurrent) }

            GeometryReader { viewport in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 2) {
                        // Always shown: with no favorites, a row of empty slots.
                        FavoritesGrid(
                            favorites: state.list.favorites,
                            selectedID: state.selectedID,
                            model: { state.model($0) },
                            onSelect: { state.select($0) },
                            actions: FavoritesGrid.Actions(
                                onRemove: { state.removeFromFavorites($0) },
                                onClose: { state.closeTab($0) },
                                dropDelegate: { id in
                                    delegate(id.map { .before($0) } ?? .endOf(.favorite))
                                }
                            ),
                            // The empty slot: the shown tab joins Favorites (or, if it is
                            // one already, a new tab starts there to be dragged in).
                            onAdd: addFavorite,
                            addHelp: canFavoriteSelected
                                ? "Add This Tab to Favorites" : "New Tab"
                        )
                        .padding(.bottom, 8)
                        ProfileLabelRow(profile: profile, menu: profileMenu)
                        ForEach(pinnedRows) { row in
                            pinnedRow(row)
                        }
                        TodayDivider(showsClear: !state.list.today.isEmpty) { state.clearToday() }
                            .onDrop(of: [.text], delegate: delegate(.endOf(.pinned)))
                        NewTabRow { state.requestCommandBar(.newTab) }
                            .onDrop(of: [.text], delegate: delegate(.topOfToday))
                        ForEach(state.list.today) { record in
                            row(record, depth: 0)
                        }
                        // Below the last Today tab: dropping here moves a tab to the end of Today.
                        Color.clear
                            .frame(height: 40)
                            .contentShape(Rectangle())
                            .onDrop(of: [.text], delegate: delegate(.endOf(.today)))
                            .contextMenu { profileMenuItems }
                    }
                    // The selection pill glides to the new row; rows open, close and move.
                    .animation(reduceMotion ? Theme.crossFade : Theme.spring, value: state.selectedID)
                    .animation(
                        reduceMotion ? Theme.crossFade : Theme.spring,
                        value: state.list.favorites.map(\.id) + pinnedRows.map(\.id) + state.list.today.map(\.id)
                    )
                    // The sidebar's empty area (around and below the rows) has the Profile menu.
                    .frame(minHeight: viewport.size.height, alignment: .top)
                    .background {
                        // Empty sidebar: the Profile menu on right-click; drag moves the
                        // window and a double-click zooms it, as on a title bar.
                        TitlebarArea()
                            .contextMenu { profileMenuItems }
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The Profile menu, for right-clicks on the sidebar's empty area.
    private var profileMenuItems: some View {
        ProfileMenuItems(model: profileMenu, profileID: profile.id, anchor: .labelRow)
    }

    @ViewBuilder
    private func pinnedRow(_ pinned: PinnedRow) -> some View {
        switch pinned {
        case .tab(let record, let depth):
            row(record, depth: depth)
        case .folder(let folder, let depth):
            FolderRow(folder: folder, depth: depth, isRenaming: state.renamingFolderID == folder.id, actions: FolderRow.Actions(
                onToggle: { state.toggleFolder(folder.id) },
                onStartRename: { state.renamingFolderID = folder.id },
                onFinishRename: { name in
                    if let name {
                        state.renameFolder(folder.id, to: name)
                    } else if state.renamingFolderID == folder.id {
                        state.renamingFolderID = nil
                    }
                },
                onNewFolderInside: { state.newFolder(in: folder.id) },
                onDelete: { state.requestDeleteFolder(folder.id) }
            ))
            .dropHint(dropHint, for: .folder(folder.id), depth: depth)
            .onDrop(of: [.text], delegate: delegate(.row(.folder(folder.id), folder: folderKind(folder))))
            .transition(rowTransition)
        case .empty(let folderID, let depth):
            // The "Empty" line of an open folder takes drops into that folder.
            EmptyFolderRow(depth: depth)
                .contentShape(Rectangle())
                .onDrop(of: [.text], delegate: delegate(.into(folderID)))
                .transition(rowTransition)
        }
    }

    private func delegate(_ target: TabDropDelegate.Target) -> TabDropDelegate {
        TabDropDelegate(state: state, target: target, hint: $dropHint)
    }

    private func folderKind(_ folder: FolderRecord) -> TabList.FolderRowKind {
        folder.isOpen && !state.list.items(inFolder: folder.id).isEmpty ? .openWithContents : .closedOrEmpty
    }

    /// Every folder with its depth, depth-first, for the tab menu's "Move to Folder".
    private var folderChoices: [TabRowView.FolderChoice] {
        let folders = state.list.folders
        let parents = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0.parentID) })
        return folders.map { folder in
            var depth = 0
            var parent = folder.parentID
            while let current = parent, depth < folders.count {
                depth += 1
                parent = parents[current] ?? nil
            }
            return TabRowView.FolderChoice(id: folder.id, title: folder.title.isEmpty ? "Untitled" : folder.title, depth: depth)
        }
    }

    @ViewBuilder
    private func row(_ record: TabRecord, depth: Int) -> some View {
        if let split = state.list.split(containing: record.id) {
            SplitRow(
                split: split,
                models: split.layout.tabIDs.compactMap { state.model($0) },
                isSelected: state.selectedID.map(split.layout.contains) ?? false,
                folderID: record.folderID,
                isPinned: record.section == .pinned,
                folders: folderChoices,
                actions: SplitRow.Actions(
                    onSelect: { state.focusSplitPane($0) },
                    onRemoveFromSplit: { state.removeFromSplit($0) },
                    onSeparate: { state.separateTabs(split.id) },
                    onCloseSplit: { state.closeSplit(split.id) },
                    onMoveToFolder: { state.moveTab(record.id, toFolder: $0) }
                ),
                selectionPill: reduceMotion ? nil : selectionPill
            )
            .padding(.leading, PinnedRow.indent(depth))
            .contentShape(Rectangle())
            .dropHint(dropHint, for: .tab(record.id), depth: depth)
            // A split drags as a whole (its lead's id), and only within the sidebar: it
            // never offers the panes' drop bands, which would pull one tab out of it.
            .onDrag {
                NSItemProvider(object: SidebarDragItem.tab(record.id).payload as NSString)
            }
            .onDrop(of: [.text], delegate: delegate(.row(.tab(record.id))))
            .transition(rowTransition)
        } else if let model = state.model(record.id) {
            TabRowView(
                model: model,
                isSelected: state.selectedID == record.id,
                isRenaming: renamingID == record.id,
                isPinned: record.section == .pinned,
                selectionPill: reduceMotion ? nil : selectionPill,
                menu: TabRowView.Menu(
                    folders: folderChoices,
                    folderID: record.folderID,
                    onAddToFavorites: { state.addToFavorites(record.id) },
                    onMoveToFolder: { state.moveTab(record.id, toFolder: $0) },
                    onNewFolder: { state.newFolder(moving: record.id) }
                ),
                onSelect: { state.select(record.id) },
                onClose: { state.closeTab(record.id) },
                onTogglePin: { state.togglePin(record.id) },
                onStartRename: { renamingID = record.id },
                onFinishRename: { name in
                    if let name { state.rename(record.id, to: name) }
                    renamingID = nil
                },
                onDragStart: { TabDragTracker.shared.began(state: state) }
            )
            .padding(.leading, PinnedRow.indent(depth))
            .contentShape(Rectangle())
            .dropHint(dropHint, for: .tab(record.id), depth: depth)
            .onDrop(of: [.text], delegate: delegate(.row(.tab(record.id))))
            .transition(rowTransition)
        }
    }
}

/// Back, Forward and Reload/Stop for the selected tab. It sits above the panel, in the
/// row of the window's traffic lights (they are on the left).
struct NavRow: View {
    @ObservedObject var state: WindowState

    private var selected: TabViewModel? { state.selected }

    var body: some View {
        HStack(spacing: 2) {
            // After the traffic lights, as in Arc.
            NavButton(symbol: "sidebar.left", help: "Hide Sidebar (⌘S)", enabled: true) {
                state.sidebarVisible.toggle()
            }
            .padding(.leading, Theme.trafficLightsWidth)
            Spacer()
            NavButton(symbol: "chevron.left", help: "Back (⌘[)", enabled: selected?.canGoBack ?? false) {
                selected?.tab?.goBack()
            }
            NavButton(symbol: "chevron.right", help: "Forward (⌘])", enabled: selected?.canGoForward ?? false) {
                selected?.tab?.goForward()
            }
            NavButton(
                symbol: (selected?.isLoading ?? false) ? "xmark" : "arrow.clockwise",
                help: (selected?.isLoading ?? false) ? "Stop" : "Reload (⌘R)",
                enabled: selected?.isLoaded ?? false
            ) {
                if selected?.isLoading ?? false {
                    selected?.tab?.stopLoading()
                } else {
                    selected?.tab?.reload()
                }
            }
        }
    }
}

struct NavButton: View {
    let symbol: String
    let help: String
    let enabled: Bool
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.themePalette) private var palette

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 24)
                .foregroundColor(enabled ? palette.secondaryText.color : palette.tertiaryText.color.opacity(0.6))
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(hovering && enabled ? palette.hover.color : .clear)
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
        .onHover { hovering = $0 }
    }
}

/// The selected tab's address as people read it (no https://, no www.), or the
/// placeholder for a new tab. Clicking it opens the command bar to edit it (⌘L), as in Arc.
struct AddressPill: View {
    let url: String
    /// Requests blocked on the page; above 0 shows the shield.
    let blockedCount: Int
    let onEdit: () -> Void

    @State private var hovering = false
    @Environment(\.themePalette) private var palette

    private var isBlank: Bool { url.isEmpty || url == "about:blank" }

    var body: some View {
        Button(action: onEdit) {
            HStack(spacing: 0) {
                Text(isBlank ? "Search or enter address" : CommandBarRanker.displayURL(url))
                    .font(Theme.ui(14))
                    .foregroundColor(isBlank ? palette.secondaryText.color : palette.primaryText.color)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                if blockedCount > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "shield.lefthalf.filled")
                        Text("\(blockedCount)")
                    }
                    .font(Theme.ui(12, .medium))
                    .foregroundColor(palette.secondaryText.color)
                    .help("\(blockedCount) ads and trackers blocked on this page")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(palette.addressFill(hovering: hovering).color)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isBlank ? "Search or enter address (⌘L)" : "\(url) (⌘L to edit)")
        .onHover { hovering = $0 }
    }
}

struct TabRowView: View {
    struct FolderChoice: Identifiable {
        let id: String
        let title: String
        let depth: Int
    }

    /// The favorites and folder items of the tab's menu.
    struct Menu {
        var folders: [FolderChoice]
        /// The folder the tab is in (nil: none).
        var folderID: String?
        var onAddToFavorites: () -> Void
        var onMoveToFolder: (String) -> Void
        /// A new folder at the top of Pinned with the tab in it.
        var onNewFolder: () -> Void
    }

    @ObservedObject var model: TabViewModel
    let isSelected: Bool
    let isRenaming: Bool
    let isPinned: Bool
    /// Shared by the rows, so the selection pill moves between them (nil: it fades).
    let selectionPill: Namespace.ID?
    let menu: Menu
    let onSelect: () -> Void
    let onClose: () -> Void
    let onTogglePin: () -> Void
    let onStartRename: () -> Void
    /// The new name, or nil when renaming was cancelled.
    let onFinishRename: (String?) -> Void
    /// A drag of the row begins (the content area shows its drop overlay).
    let onDragStart: () -> Void

    @State private var hovering = false
    @Environment(\.themePalette) private var palette
    @State private var draft = ""
    @State private var renameFinished = false
    @FocusState private var draftFocused: Bool

    /// The title with the memory of the page's process, read when the pointer comes over it.
    private var memoryHelp: String {
        guard model.isLoaded else { return "\(model.displayTitle)\nAsleep: uses no memory. Click to load it again" }
        guard let bytes = model.processMemory else { return model.displayTitle }
        return "\(model.displayTitle)\nMemory: \(MemoryUsage.format(bytes))"
    }

    var body: some View {
        HStack(spacing: 8) {
            TabIcon(model: model)
                .frame(width: 16, height: 16)
                // Asleep (or not loaded since launch): a dimmer icon, as in Chrome and Arc.
                .opacity(model.isLoaded || isSelected ? 1 : 0.45)

            if isRenaming {
                TextField("Tab name", text: $draft)
                    .textFieldStyle(.plain)
                    .foregroundColor(palette.primaryText.color)
                    .focused($draftFocused)
                    .onSubmit { finishRename(draft) }
                    .onExitCommand { finishRename(nil) }
                    // Clicking elsewhere keeps the new name, as in Finder.
                    .onChange(of: draftFocused) {
                        if !draftFocused { finishRename(draft) }
                    }
                    .onAppear {
                        draft = model.displayTitle
                        renameFinished = false
                        draftFocused = true
                    }
            } else {
                Text(model.displayTitle)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundColor(palette.primaryText.color)
                    .help(hovering ? memoryHelp : "")
            }

            Spacer(minLength: 0)

            if hovering && !isRenaming {
                // A loaded pinned tab unloads first ("—", its process ends); unloaded, "×"
                // removes it from the sidebar. ⌘Z takes either back.
                let unloads = isPinned && model.isLoaded
                Button(action: onClose) {
                    Image(systemName: unloads ? "minus" : "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .foregroundColor(palette.secondaryText.color)
                .help(unloads ? "Unload Tab (⌘W)" : isPinned ? "Remove from Sidebar (⌘W)" : "Close Tab (⌘W)")
            }
        }
        .font(Theme.rowFont)
        .padding(.horizontal, 10)
        .frame(height: Theme.tabRowHeight)
        .background {
            if isSelected {
                let pill = RoundedRectangle(cornerRadius: Theme.rowRadius).fill(palette.selection.color)
                if let selectionPill {
                    pill.matchedGeometryEffect(id: "selection", in: selectionPill)
                } else {
                    pill
                }
            } else if hovering {
                RoundedRectangle(cornerRadius: Theme.rowRadius).fill(palette.hover.color)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onSelect)
        .simultaneousGesture(TapGesture(count: 2).onEnded(onStartRename))
        .closesOnMiddleClick(onClose)
        .contextMenu {
            Button("Add to Favorites", action: menu.onAddToFavorites)
            SwiftUI.Menu("Move to Folder") {
                ForEach(menu.folders) { choice in
                    Button(String(repeating: "    ", count: choice.depth) + choice.title) { menu.onMoveToFolder(choice.id) }
                        .disabled(choice.id == menu.folderID)
                }
                if !menu.folders.isEmpty { Divider() }
                Button("New Folder", action: menu.onNewFolder)
            }
            Divider()
            Button(isPinned ? "Unpin Tab" : "Pin Tab", action: onTogglePin)
            Button("Rename…", action: onStartRename)
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(model.url, forType: .string)
            }
            KeepAwakeToggle(tabID: model.id)
            Divider()
            Button("Close Tab", action: onClose)
        }
        .onDrag {
            onDragStart()
            return NSItemProvider(object: SidebarDragItem.tab(model.id).payload as NSString)
        }
    }

    /// Ends renaming once: Enter, Esc (nil) or losing focus, whichever comes first.
    private func finishRename(_ name: String?) {
        guard isRenaming, !renameFinished else { return }
        renameFinished = true
        onFinishRename(name)
    }
}

struct TabIcon: View {
    @ObservedObject var model: TabViewModel
    @Environment(\.themePalette) private var palette

    var body: some View {
        // A known icon (live, or saved for the site) stays put while the page loads or
        // reloads; the spinner is only for a page that has no icon yet.
        Group {
            if model.isCrashed {
                Image(systemName: "exclamationmark.triangle")
            } else if InternalPage(url: model.record.url) == .history {
                Image(systemName: "clock.arrow.circlepath")
            } else if let favicon = model.favicon {
                Image(nsImage: favicon).resizable().interpolation(.high)
            } else if model.isLoading {
                ProgressView().controlSize(.small).scaleEffect(0.6)
            } else {
                Image(systemName: "globe")
            }
        }
        .foregroundColor(palette.secondaryText.color)
    }
}

/// The line between Pinned and Today; dropping a tab on it pins the tab. "Clear" at its
/// end archives every Today tab (shown only while there are some).
struct TodayDivider: View {
    let showsClear: Bool
    let onClear: () -> Void

    @State private var hovering = false
    @Environment(\.themePalette) private var palette

    var body: some View {
        HStack(spacing: 8) {
            Rectangle()
                .fill(palette.hairline.color)
                .frame(height: 1)
            if showsClear {
                Button(action: onClear) {
                    Text("Clear")
                        .font(Theme.ui(12, .medium))
                        .foregroundColor(hovering ? palette.secondaryText.color : palette.tertiaryText.color)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Archive all Today tabs")
                .onHover { hovering = $0 }
            }
        }
        .frame(height: 22)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .help("Drop a tab here to pin it")
    }
}

/// "+ New Tab": a dim plus and label, no background (brighter on hover).
struct NewTabRow: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            NewTabLabel(hovering: hovering)
        }
        .buttonStyle(.plain)
        .help("New Tab (⌘T)")
        .onHover { hovering = $0 }
    }
}

struct NewTabLabel: View {
    var hovering = false
    @Environment(\.themePalette) private var palette

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .medium))
                .frame(width: 16, height: 16)
            Text("New Tab")
            Spacer(minLength: 0)
        }
        .font(Theme.rowFont)
        .foregroundColor(hovering ? palette.primaryText.color : palette.secondaryText.color)
        .padding(.horizontal, 10)
        .frame(height: Theme.tabRowHeight)
        .contentShape(Rectangle())
    }
}

/// What a sidebar row drags, as text: a tab's id, or "folder:" and a folder's id.
enum SidebarDragItem: Equatable {
    case tab(String)
    case folder(String)

    static let folderPrefix = "folder:"

    var payload: String {
        switch self {
        case .tab(let id): return id
        case .folder(let id): return Self.folderPrefix + id
        }
    }

    init(payload: String) {
        if payload.hasPrefix(Self.folderPrefix) {
            self = .folder(String(payload.dropFirst(Self.folderPrefix.count)))
        } else {
            self = .tab(payload)
        }
    }
}

/// Knows when a sidebar tab is being dragged, so the content area can show its drop
/// overlay. SwiftUI says when a drag starts but not when it ends: the mouse button
/// coming up ends it. Each window observes it (there may be several).
final class TabDragTracker {
    static let shared = TabDragTracker()
    /// Told the window state whose sidebar started the drag; nil: the drag ended.
    private var observers: [ObjectIdentifier: (WindowState?) -> Void] = [:]
    private var timer: Timer?

    func observe(_ owner: AnyObject, _ block: @escaping (WindowState?) -> Void) {
        observers[ObjectIdentifier(owner)] = block
    }

    func remove(_ owner: AnyObject) {
        observers[ObjectIdentifier(owner)] = nil
    }

    func began(state: WindowState) {
        notify(state)
        timer?.invalidate()
        // The drag runs in the event tracking run loop mode, so this fires once it is over.
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            if NSEvent.pressedMouseButtons & 1 == 0 { self?.ended() }
        }
    }

    func ended() {
        timer?.invalidate()
        timer = nil
        notify(nil)
    }

    private func notify(_ state: WindowState?) {
        for block in observers.values { block(state) }
    }
}

/// Where a drag over the sidebar would drop: the row and the zone of it under the pointer.
struct DropHint: Equatable {
    var target: TabListItem
    var zone: DropZone
}

/// Drops a dragged tab or folder (SidebarDragItem). On a Pinned or Today row (`.row`), by
/// the zone under the pointer (`TabList.dropZone`): before or after a tab; before, into
/// or after a folder (an open folder's bottom edge is the start of its contents), at any
/// depth, with a hint drawn meanwhile and a closed folder springing open after a moment.
/// On a folder's "Empty" line, into that folder. Also before a Favorites tile, at the end
/// of Pinned's top level, of Favorites or of Today, or at the top of Today ("New Tab").
/// Folders only go into Pinned; the TabList refuses a folder into itself or its subfolders.
struct TabDropDelegate: DropDelegate {
    enum Target {
        /// A Pinned or Today row; `folder` tells a folder row's kind.
        case row(TabListItem, folder: TabList.FolderRowKind? = nil)
        case into(String)
        case before(String)
        // Qualified: SwiftUI (macOS 15) has its own TabSection.
        case endOf(UsunCore.TabSection)
        case topOfToday
    }

    let state: WindowState
    let target: Target
    @Binding var hint: DropHint?

    init(state: WindowState, target: Target, hint: Binding<DropHint?> = .constant(nil)) {
        self.state = state
        self.target = target
        _hint = hint
    }

    func dropEntered(info: DropInfo) {
        update(info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        guard let item = hintItem else { return }
        if hint?.target == item { hint = nil }
        if case .folder(let id) = item { FolderSpringLoader.shared.cancel(id) }
    }

    func performDrop(info: DropInfo) -> Bool {
        let zone = self.zone(info)
        hint = nil
        FolderSpringLoader.shared.cancelAll()
        guard let provider = info.itemProviders(for: [.text]).first,
              provider.canLoadObject(ofClass: NSString.self)
        else { return false }
        provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let payload = (object as? NSString).map(String.init) else { return }
            DispatchQueue.main.async {
                drop(SidebarDragItem(payload: payload), zone: zone)
            }
        }
        return true
    }

    /// The row this delegate hints at: a `.row`'s item, or the folder of an "Empty" line.
    private var hintItem: TabListItem? {
        switch target {
        case .row(let item, _): return item
        case .into(let folderID): return .folder(folderID)
        default: return nil
        }
    }

    private func zone(_ info: DropInfo) -> DropZone? {
        switch target {
        case .row(_, let folder):
            return TabList.dropZone(atY: info.location.y, height: Theme.tabRowHeight, folder: folder)
        case .into: return .into
        default: return nil
        }
    }

    private func update(_ info: DropInfo) {
        guard let item = hintItem, let zone = zone(info) else { return }
        let next = DropHint(target: item, zone: zone)
        if hint != next { hint = next }
        // A closed folder under the pointer opens after a moment, so its contents can be reached.
        if case .folder(let id) = item {
            if zone == .into, state.list.folder(id: id)?.isOpen == false {
                FolderSpringLoader.shared.arm(id, state: state)
            } else {
                FolderSpringLoader.shared.cancel(id)
            }
        }
    }

    private func drop(_ item: SidebarDragItem, zone: DropZone?) {
        let dragged: TabListItem
        switch item {
        case .tab(let id): dragged = .tab(id)
        case .folder(let id): dragged = .folder(id)
        }
        switch target {
        case .row(let rowItem, _):
            if let zone { state.drop(dragged, on: rowItem, zone: zone) }
        case .into(let folderID):
            state.drop(dragged, on: .folder(folderID), zone: .into)
        case .before(let targetID):
            if case .tab(let id) = dragged { state.moveTab(id, before: targetID) }
        case .endOf(let section):
            switch dragged {
            case .tab(let id): state.moveTab(id, toEndOf: section)
            case .folder(let id): if section == .pinned { state.moveFolder(id, intoFolder: nil) }
            }
        case .topOfToday:
            if case .tab(let id) = dragged { state.moveTabToTopOfToday(id) }  // folders live in Pinned only
        }
    }
}

/// Opens a closed folder when a drag rests on it (spring-loading, as in the Finder).
@MainActor
final class FolderSpringLoader {
    static let shared = FolderSpringLoader()
    static let delay: TimeInterval = 0.6

    private var pending: (folderID: String, work: DispatchWorkItem)?

    func arm(_ folderID: String, state: WindowState) {
        guard pending?.folderID != folderID else { return }
        cancelAll()
        let work = DispatchWorkItem { [weak self, weak state] in
            self?.pending = nil
            guard let state, state.list.folder(id: folderID)?.isOpen == false else { return }
            state.toggleFolder(folderID)
        }
        pending = (folderID, work)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.delay, execute: work)
    }

    func cancel(_ folderID: String) {
        if pending?.folderID == folderID { cancelAll() }
    }

    func cancelAll() {
        pending?.work.cancel()
        pending = nil
    }
}

extension View {
    /// Draws `hint` when it is about `item`'s row: an insertion line at the row's top or
    /// bottom at its indent (one level deeper for the start of a folder's contents), or an
    /// outline around a folder that takes the drop.
    func dropHint(_ hint: DropHint?, for item: TabListItem, depth: Int) -> some View {
        overlay {
            if let hint, hint.target == item {
                switch hint.zone {
                case .before, .after, .intoStart:
                    let indent = PinnedRow.indent(hint.zone == .intoStart ? depth + 1 : depth)
                    VStack(spacing: 0) {
                        if hint.zone != .before { Spacer(minLength: 0) }
                        Capsule().fill(Theme.astralBlue).frame(height: 2)
                        if hint.zone == .before { Spacer(minLength: 0) }
                    }
                    .padding(.leading, indent + 6)
                    .padding(.trailing, 6)
                    .offset(y: hint.zone == .before ? -1 : 1)
                    .allowsHitTesting(false)
                case .into:
                    RoundedRectangle(cornerRadius: Theme.rowRadius)
                        .strokeBorder(Theme.astralBlue, lineWidth: 1.5)
                        .padding(.leading, PinnedRow.indent(depth))
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

/// Middle-click on a row closes the tab under the pointer. SwiftUI has no middle-click
/// gesture: one event monitor serves every row, and a row under the pointer leaves its
/// action here. (An AppKit view per row did it before, but SwiftUI rebuilds its keyboard
/// loop from every AppKit view it hosts on each frame of an animation: a folder opening
/// over several Profiles' rows ran at half speed, bench-library.)
@MainActor
final class MiddleClick {
    static let shared = MiddleClick()

    private var target: (id: UUID, action: () -> Void)?
    private var monitor: Any?

    /// The row `id` is under the pointer (or no longer is).
    func hover(_ inside: Bool, id: UUID, action: @escaping () -> Void) {
        if inside {
            target = (id, action)
            startMonitoring()
        } else if target?.id == id {
            target = nil
        }
    }

    private func startMonitoring() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .otherMouseUp]) { [weak self] event in
            guard event.buttonNumber == 2, let self, let target = self.target else { return event }
            if event.type == .otherMouseUp {
                self.target = nil  // the row goes; the one sliding under the pointer hovers anew
                target.action()
            }
            return nil
        }
    }
}

extension View {
    /// Middle-click on this view (a tab's row) runs `action` (closes the tab).
    func closesOnMiddleClick(_ action: @escaping () -> Void) -> some View {
        modifier(MiddleClickModifier(action: action))
    }
}

private struct MiddleClickModifier: ViewModifier {
    let action: () -> Void
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onHover { MiddleClick.shared.hover($0, id: id, action: action) }
            .onDisappear { MiddleClick.shared.hover(false, id: id, action: action) }
    }
}
