import SwiftUI
import UniformTypeIdentifiers
import UsunCore

/// A profile's sidebar, laid out as in Arc: the address pill, the favorites grid, the
/// small profile label row, Pinned (tabs and folders), a divider, New Tab, then Today.
struct SidebarView: View {
    @ObservedObject var state: WindowState
    /// The shown profile (its current name, icon and theme).
    let profile: ProfileRecord
    let canDeleteProfile: Bool
    let onEditProfile: () -> Void
    let onDeleteProfile: () -> Void

    @State private var renamingID: String?
    @Namespace private var selectionPill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selected: TabViewModel? { state.selected }

    /// New rows slide in from the left and fade in; closed rows fade out while the rows
    /// below move up into their place. With Reduce Motion: fades only.
    private var rowTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(insertion: .opacity.combined(with: .offset(x: -14)), removal: .opacity)
    }

    var body: some View {
        let pinnedRows = PinnedRow.rows(state.list.pinnedTree)
        VStack(alignment: .leading, spacing: 10) {
            AddressPill(url: selected?.url ?? "", blockedCount: selected?.blockedCount ?? 0) { state.requestCommandBar(.editCurrent) }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 2) {
                    if !state.list.favorites.isEmpty {
                        FavoritesGrid(
                            favorites: state.list.favorites,
                            selectedID: state.selectedID,
                            model: { state.model($0) },
                            onSelect: { state.select($0) }
                        )
                        .padding(.bottom, 8)
                    }
                    ProfileLabelRow(profile: profile, actions: ProfileLabelRow.Actions(
                        canDelete: canDeleteProfile, onEdit: onEditProfile, onDelete: onDeleteProfile
                    ))
                    ForEach(pinnedRows) { row in
                        pinnedRow(row)
                    }
                    TodayDivider(showsClear: !state.list.today.isEmpty) { state.clearToday() }
                        .onDrop(of: [.text], delegate: TabDropDelegate(state: state, target: .endOf(.pinned)))
                    NewTabRow { state.requestCommandBar(.newTab) }
                        .onDrop(of: [.text], delegate: TabDropDelegate(state: state, target: .topOfToday))
                    ForEach(state.list.today) { record in
                        row(record, depth: 0)
                    }
                    // Below the last Today tab: dropping here moves a tab to the end of Today.
                    Color.clear
                        .frame(height: 40)
                        .contentShape(Rectangle())
                        .onDrop(of: [.text], delegate: TabDropDelegate(state: state, target: .endOf(.today)))
                }
                // The selection pill glides to the new row; rows open, close and move.
                .animation(reduceMotion ? Theme.crossFade : Theme.spring, value: state.selectedID)
                .animation(
                    reduceMotion ? Theme.crossFade : Theme.spring,
                    value: state.list.favorites.map(\.id) + pinnedRows.map(\.id) + state.list.today.map(\.id)
                )
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func pinnedRow(_ pinned: PinnedRow) -> some View {
        switch pinned {
        case .tab(let record, let depth):
            row(record, depth: depth)
        case .folder(let folder, let depth):
            FolderRow(folder: folder, depth: depth) { state.toggleFolder(folder.id) }
                .transition(rowTransition)
        case .empty(_, let depth):
            EmptyFolderRow(depth: depth)
                .transition(rowTransition)
        }
    }

    @ViewBuilder
    private func row(_ record: TabRecord, depth: Int) -> some View {
        if let model = state.model(record.id) {
            TabRowView(
                model: model,
                isSelected: state.selectedID == record.id,
                isRenaming: renamingID == record.id,
                isPinned: record.section == .pinned,
                selectionPill: reduceMotion ? nil : selectionPill,
                onSelect: { state.select(record.id) },
                onClose: { state.closeTab(record.id) },
                onTogglePin: { state.togglePin(record.id) },
                onStartRename: { renamingID = record.id },
                onFinishRename: { name in
                    if let name { state.rename(record.id, to: name) }
                    renamingID = nil
                }
            )
            .padding(.leading, PinnedRow.indent(depth))
            .onDrop(of: [.text], delegate: TabDropDelegate(state: state, target: .before(record.id)))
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
                    .font(Theme.ui(13))
                    .foregroundColor(isBlank ? palette.secondaryText.color : palette.primaryText.color)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                if blockedCount > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "shield.lefthalf.filled")
                        Text("\(blockedCount)")
                    }
                    .font(Theme.ui(11, .medium))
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

private struct TabRowView: View {
    @ObservedObject var model: TabViewModel
    let isSelected: Bool
    let isRenaming: Bool
    let isPinned: Bool
    /// Shared by the rows, so the selection pill moves between them (nil: it fades).
    let selectionPill: Namespace.ID?
    let onSelect: () -> Void
    let onClose: () -> Void
    let onTogglePin: () -> Void
    let onStartRename: () -> Void
    /// The new name, or nil when renaming was cancelled.
    let onFinishRename: (String?) -> Void

    @State private var hovering = false
    @Environment(\.themePalette) private var palette
    @State private var draft = ""
    @State private var renameFinished = false
    @FocusState private var draftFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TabIcon(model: model)
                .frame(width: 16, height: 16)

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
            }

            Spacer(minLength: 0)

            if hovering && !isRenaming {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .foregroundColor(palette.secondaryText.color)
                .help("Close Tab (⌘W)")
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
        .overlay(MiddleClickCatcher(action: onClose))
        .contextMenu {
            Button(isPinned ? "Unpin Tab" : "Pin Tab", action: onTogglePin)
            Button("Rename…", action: onStartRename)
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(model.url, forType: .string)
            }
            Divider()
            Button("Close Tab", action: onClose)
        }
        .onDrag { NSItemProvider(object: model.id as NSString) }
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
        Group {
            if model.isLoading {
                ProgressView().controlSize(.small).scaleEffect(0.6)
            } else if model.isCrashed {
                Image(systemName: "exclamationmark.triangle")
            } else if let favicon = model.favicon {
                Image(nsImage: favicon).resizable().interpolation(.high)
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
                        .font(Theme.ui(11, .medium))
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

/// Drops a dragged tab (its id as text): before a tab, at the end of Pinned's top level
/// or of Today, or at the top of Today ("New Tab").
private struct TabDropDelegate: DropDelegate {
    enum Target {
        case before(String)
        // Qualified: SwiftUI (macOS 15) has its own TabSection.
        case endOf(UsunCore.TabSection)
        case topOfToday
    }

    let state: WindowState
    let target: Target

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let provider = info.itemProviders(for: [.text]).first,
              provider.canLoadObject(ofClass: NSString.self)
        else { return false }
        provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let id = (object as? NSString).map(String.init) else { return }
            DispatchQueue.main.async {
                switch target {
                case .before(let targetID): state.moveTab(id, before: targetID)
                case .endOf(let section): state.moveTab(id, toEndOf: section)
                case .topOfToday: state.moveTabToTopOfToday(id)
                }
            }
        }
        return true
    }
}

/// Middle-click on a row closes the tab. SwiftUI has no middle-click gesture, so this
/// view takes part in hit-testing only for "other mouse" events and lets clicks through.
private struct MiddleClickCatcher: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView() }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.action = action
    }

    final class CatcherView: NSView {
        var action: (() -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            switch NSApp.currentEvent?.type {
            case .otherMouseDown, .otherMouseUp: return super.hitTest(point)
            default: return nil
            }
        }

        override func otherMouseDown(with event: NSEvent) {}

        override func otherMouseUp(with event: NSEvent) {
            if event.buttonNumber == 2 { action?() }
        }
    }
}
