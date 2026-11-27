import SwiftUI
import UniformTypeIdentifiers
import UsunCore

/// A profile's sidebar inside the panel: its title row, the address field, Pinned and
/// Today tabs, New Tab.
struct SidebarView: View {
    @ObservedObject var state: WindowState
    /// The shown profile (its current name, icon and color).
    let profile: ProfileRecord
    let onEditProfile: () -> Void

    @State private var address = ""
    @FocusState private var addressFocused: Bool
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
        VStack(alignment: .leading, spacing: 10) {
            ProfileTitleRow(profile: profile, onEdit: onEditProfile)

            TextField("Search or enter address", text: $address)
                .textFieldStyle(.plain)
                .font(Theme.ui(13))
                .foregroundColor(Theme.foreground)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.white.opacity(addressFocused ? 0.10 : 0.06))
                )
                .focused($addressFocused)
                .excludedFromProfileSwipe()  // it scrolls its text sideways
                .onSubmit(submitAddress)
                .onExitCommand {
                    syncAddress()
                    addressFocused = false
                }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 2) {
                    ForEach(state.list.pinned) { record in
                        row(record)
                    }
                    TodayDivider(showsClear: !state.list.today.isEmpty) { state.clearToday() }
                        .onDrop(of: [.text], delegate: TabDropDelegate(state: state, target: nil, section: .pinned))
                    ForEach(state.list.today) { record in
                        row(record)
                    }
                    NewTabRow { state.newTabForTyping() }
                        .onDrop(of: [.text], delegate: TabDropDelegate(state: state, target: nil, section: .today))
                }
                // The selection pill glides to the new row; rows open, close and move.
                .animation(reduceMotion ? Theme.crossFade : Theme.spring, value: state.selectedID)
                .animation(reduceMotion ? Theme.crossFade : Theme.spring, value: state.list.all.map(\.id))
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            syncAddress()
            if state.selected?.url == "about:blank" { addressFocused = true }
        }
        .onChange(of: state.selectedID) { syncAddress() }
        .onChange(of: selected?.url) {
            if !addressFocused { syncAddress() }
        }
        .onChange(of: addressFocused) {
            if !addressFocused { syncAddress() }
        }
        .onChange(of: state.addressFocusRequest) { addressFocused = true }
    }

    @ViewBuilder
    private func row(_ record: TabRecord) -> some View {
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
            .onDrop(of: [.text], delegate: TabDropDelegate(state: state, target: record.id, section: record.section))
            .transition(rowTransition)
        }
    }

    /// Shows the selected tab's address (blank for a new tab, so the placeholder shows).
    private func syncAddress() {
        let url = selected?.url ?? ""
        address = url == "about:blank" ? "" : url
    }

    private func submitAddress() {
        guard let url = state.resolver.resolve(address) else { return }
        if let tab = selected?.tab, !tab.isClosed {
            tab.loadURL(url.absoluteString)
        } else {
            state.newTab(url: url)
        }
        addressFocused = false
        // After SwiftUI has let go of the text field, hand the keyboard to the page.
        DispatchQueue.main.async { state.selected?.tab?.focusPage() }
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

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 24)
                .foregroundColor(enabled ? Theme.foreground : Theme.dim)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.white.opacity(hovering && enabled ? 0.08 : 0))
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
        .onHover { hovering = $0 }
    }
}

/// The profile's icon and name above the address field, with an edit button (⌘,).
struct ProfileTitleRow: View {
    let profile: ProfileRecord
    let onEdit: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Text(profile.icon)
                .font(.system(size: 15))
            Text(profile.name)
                .font(Theme.ui(13, .semibold))
                .foregroundColor(Theme.foreground)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button(action: onEdit) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12))
                    .frame(width: 24, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.white.opacity(hovering ? 0.08 : 0))
                    )
            }
            .buttonStyle(.plain)
            .foregroundColor(Theme.muted)
            .help("Edit Profile (⌘,)")
            .onHover { hovering = $0 }
        }
        .padding(.horizontal, 6)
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
                    .foregroundColor(Theme.foreground)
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
                    .foregroundColor(Theme.rowText)
            }

            Spacer(minLength: 0)

            if hovering && !isRenaming {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .foregroundColor(Theme.muted)
                .help("Close Tab (⌘W)")
            }
        }
        .font(Theme.ui(13))
        .padding(.horizontal, 10)
        .frame(height: Theme.tabRowHeight)
        .background {
            if isSelected {
                let pill = RoundedRectangle(cornerRadius: Theme.rowRadius).fill(Theme.selectionFill)
                if let selectionPill {
                    pill.matchedGeometryEffect(id: "selection", in: selectionPill)
                } else {
                    pill
                }
            } else if hovering {
                RoundedRectangle(cornerRadius: Theme.rowRadius).fill(Theme.rowHover)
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
        .foregroundColor(Theme.muted)
    }
}

/// The line between Pinned and Today; dropping a tab on it pins the tab. "Clear" at its
/// end archives every Today tab (shown only while there are some).
struct TodayDivider: View {
    let showsClear: Bool
    let onClear: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 1)
            if showsClear {
                Button(action: onClear) {
                    Text("Clear")
                        .font(Theme.ui(11, .medium))
                        .foregroundColor(hovering ? Theme.muted : Theme.dim)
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

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .medium))
                .frame(width: 16, height: 16)
            Text("New Tab")
            Spacer(minLength: 0)
        }
        .font(Theme.ui(13))
        .foregroundColor(hovering ? Theme.muted : Theme.muted.opacity(0.65))
        .padding(.horizontal, 10)
        .frame(height: Theme.tabRowHeight)
        .contentShape(Rectangle())
    }
}

/// Drops a dragged tab (its id as text) before `target`, or at the end of `section`.
private struct TabDropDelegate: DropDelegate {
    let state: WindowState
    let target: String?
    // Qualified: SwiftUI (macOS 15) has its own TabSection.
    let section: UsunCore.TabSection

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
                if let target {
                    state.moveTab(id, before: target)
                } else {
                    state.moveTab(id, toEndOf: section)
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
