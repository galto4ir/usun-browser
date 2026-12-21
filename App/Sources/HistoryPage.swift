import AppKit
import SwiftUI
import UsunCore

/// What the History page reads and changes: the current Profile's history.
protocol HistoryPageProvider: AnyObject {
    func historyEntries(before: HistoryEntry?, limit: Int) -> [HistoryEntry]
    func historySearch(_ query: String, limit: Int) -> [HistoryEntry]
    func historyIcon(forURL url: String) -> NSImage?
    func deleteHistory(ids: [Int64])
    /// Forgets pages visited since `date`; nil: everything (after asking).
    func clearHistory(since date: Date?)
}

/// The History page over a chrome://history tab (spec 2026-12-21): this Profile's pages,
/// newest first, grouped by day, searchable; each can be opened or forgotten.
final class HistoryPageModel: ObservableObject {
    weak var provider: HistoryPageProvider?
    /// Opens a page: here (false) or in a new tab (true).
    var onOpen: ((String, Bool) -> Void)?

    @Published var query = "" {
        didSet { if query != oldValue { reload() } }
    }
    @Published private(set) var days: [HistoryDay] = []
    @Published private(set) var isEmpty = true
    @Published private(set) var canLoadMore = false
    /// Bumped to put the keyboard in the search field.
    @Published private(set) var focusRequest = 0

    private var entries: [HistoryEntry] = []
    private var icons: [String: NSImage?] = [:]

    static let pageSize = 120
    static let searchLimit = 300

    /// Reads the first page again (shown, searched, cleared).
    func reload() {
        guard let provider else { return }
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if words.isEmpty {
            entries = provider.historyEntries(before: nil, limit: Self.pageSize)
            canLoadMore = entries.count == Self.pageSize
        } else {
            entries = provider.historySearch(words, limit: Self.searchLimit)
            canLoadMore = false
        }
        regroup()
    }

    /// The next page, when the list's end comes into view.
    func loadMore() {
        guard canLoadMore, let provider, let last = entries.last else { return }
        let more = provider.historyEntries(before: last, limit: Self.pageSize)
        canLoadMore = more.count == Self.pageSize
        entries += more
        regroup()
    }

    func open(_ entry: HistoryEntry, newTab: Bool) {
        onOpen?(entry.url, newTab)
    }

    func delete(_ entry: HistoryEntry) {
        provider?.deleteHistory(ids: [entry.id])
        withAnimation(.easeOut(duration: 0.2)) {
            entries.removeAll { $0.id == entry.id }
            regroup()
        }
    }

    /// Clear › Last Hour, Today or All Time.
    func clear(since date: Date?) {
        provider?.clearHistory(since: date)
        if date != nil { reload() }  // All Time asks first, then reloads (historyWasCleared)
    }

    func focus() { focusRequest += 1 }

    func icon(for entry: HistoryEntry) -> NSImage? {
        let host = CrashReport.host(of: entry.url) ?? entry.url
        if let cached = icons[host] { return cached }
        let icon = provider?.historyIcon(forURL: entry.url)
        icons[host] = icon
        return icon
    }

    private func regroup() {
        days = HistoryDay.group(entries)
        isEmpty = entries.isEmpty
    }
}

struct HistoryPageView: View {
    @ObservedObject var model: HistoryPageModel

    var body: some View {
        ZStack {
            WelcomeCardBackground()
            VStack(spacing: 0) {
                header
                    .padding(.top, 46)
                HistorySearchField(model: model)
                    .padding(.top, 22)
                list
                    .padding(.top, 18)
            }
            .frame(maxWidth: 760)
            .padding(.horizontal, 40)
        }
        .environment(\.colorScheme, .dark)
        .onAppear { model.reload() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("History")
                .font(Theme.display(40)).foregroundColor(Theme.foreground)
                .shadow(color: Theme.cosmicViolet.opacity(0.45), radius: 24)
            Spacer()
            Menu {
                Button("Last Hour") { model.clear(since: Date().addingTimeInterval(-3600)) }
                Button("Today") { model.clear(since: Calendar.current.startOfDay(for: Date())) }
                Divider()
                Button("All Time…") { model.clear(since: nil) }
            } label: {
                Label("Clear", systemImage: "trash")
                    .font(Theme.ui(13, .medium))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .foregroundColor(Theme.muted)
            .help("Forget the pages you visited in the last hour, today, or ever")
        }
    }

    @ViewBuilder private var list: some View {
        if model.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: model.query.isEmpty ? "clock" : "magnifyingglass")
                    .font(.system(size: 30, weight: .light)).foregroundColor(Theme.muted.opacity(0.7))
                Text(model.query.isEmpty ? "Pages you visit will show up here."
                                         : "No pages match “\(model.query)”.")
                    .font(Theme.ui(14)).foregroundColor(Theme.muted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 80)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(model.days) { day in
                        Section {
                            ForEach(day.entries) { entry in
                                HistoryRow(entry: entry, icon: model.icon(for: entry), model: model)
                            }
                        } header: {
                            DayHeader(title: day.title, count: day.entries.count)
                        }
                    }
                    if model.canLoadMore {
                        ProgressView().controlSize(.small)
                            .frame(maxWidth: .infinity).padding(.vertical, 16)
                            .onAppear { model.loadMore() }
                    }
                }
                .padding(.bottom, 40)
            }
            .scrollIndicators(.automatic)
        }
    }
}

/// A day's title, pinned at the top while its pages scroll under it.
private struct DayHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(Theme.ui(13, .semibold)).foregroundColor(Theme.foreground)
            Text(count == 1 ? "1 page" : "\(count) pages")
                .font(Theme.ui(12)).foregroundColor(Theme.muted.opacity(0.8))
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.top, 16).padding(.bottom, 8)
        .background(
            LinearGradient(colors: [Color(hex: 0x070B1F), Color(hex: 0x070B1F).opacity(0.85), .clear],
                           startPoint: .top, endPoint: .bottom)
        )
    }
}

/// One page: icon, title, host and time; click opens it here, ⌘-click in a new tab. ✕ on
/// hover forgets it.
private struct HistoryRow: View {
    let entry: HistoryEntry
    let icon: NSImage?
    @ObservedObject var model: HistoryPageModel
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable().interpolation(.high)
                } else {
                    Image(systemName: "globe").foregroundColor(Theme.muted)
                }
            }
            .frame(width: 18, height: 18)
            .frame(width: 30, height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title.isEmpty ? entry.url : entry.title)
                    .font(Theme.ui(13.5, .medium)).foregroundColor(Theme.foreground)
                    .lineLimit(1).truncationMode(.tail)
                Text(Self.place(of: entry.url))
                    .font(Theme.ui(12)).foregroundColor(Theme.muted)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 12)
            if hovering {
                Button { model.delete(entry) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.white.opacity(0.1)))
                }
                .buttonStyle(.plain)
                .foregroundColor(Theme.muted)
                .help("Remove from History")
                .transition(.opacity)
            }
            Text(entry.lastVisit.formatted(date: .omitted, time: .shortened))
                .font(Theme.ui(12).monospacedDigit()).foregroundColor(Theme.muted.opacity(0.85))
                .frame(minWidth: 52, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.white.opacity(hovering ? 0.07 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onTapGesture {
            model.open(entry, newTab: NSEvent.modifierFlags.contains(.command))
        }
        .contextMenu {
            Button("Open") { model.open(entry, newTab: false) }
            Button("Open in New Tab") { model.open(entry, newTab: true) }
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.url, forType: .string)
            }
            Divider()
            Button("Remove from History") { model.delete(entry) }
        }
        .help(entry.url)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// "github.com/galto4ir/usun-browser": host and path, without the scheme and "www.".
    static func place(of url: String) -> String {
        guard let parts = URLComponents(string: url), let host = parts.host else { return url }
        let name = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let path = parts.path == "/" ? "" : parts.path
        return name + path
    }
}

/// The History page's search: filters as you type; Esc clears it.
private struct HistorySearchField: View {
    @ObservedObject var model: HistoryPageModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(focused ? Theme.astralBlue : Theme.muted)
            TextField("Search History", text: $model.query)
                .textFieldStyle(.plain)
                .font(Theme.ui(15))
                .foregroundColor(Theme.foreground)
                .focused($focused)
                .onKeyPress(.escape) {
                    guard !model.query.isEmpty else { return .ignored }
                    model.query = ""
                    return .handled
                }
            if !model.query.isEmpty {
                Button { model.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(Theme.muted)
                }
                .buttonStyle(.plain)
                .help("Clear the search")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(Capsule().fill(Color.white.opacity(focused ? 0.1 : 0.07)))
        .overlay(Capsule().strokeBorder(
            focused ? AnyShapeStyle(Theme.signature) : AnyShapeStyle(Color.white.opacity(0.12)), lineWidth: 1))
        .contentShape(Capsule())
        .onTapGesture { focused = true }
        .onChange(of: model.focusRequest) { focused = true }
        .animation(.easeOut(duration: 0.15), value: focused)
    }
}
