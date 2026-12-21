import AppKit
import UsunCore

/// How the command bar was opened: ⌘T opens what you pick in a new tab; ⌘L (or a click
/// on the address) loads it in the selected tab.
enum CommandBarMode {
    case newTab
    case editCurrent
    /// Picks what an empty split pane shows (⌘D, ⇧⌘D).
    case pickForPane
}

/// Ids of the commands the command bar offers (spec §6.4; splits come with split view).
enum CommandBarCommandID {
    static let newProfile = "new-profile"
    static let toggleSidebar = "toggle-sidebar"
    static let copyURL = "copy-url"
    static let archiveTab = "archive-tab"
    static let bookmark = "bookmark"
    static let clearHistory = "clear-history"
    static let siteBlocking = "site-blocking"
    static let splitRight = "split-right"
    static let splitDown = "split-down"
    static let separateTabs = "separate-tabs"
}

/// How one result row looks.
struct CommandBarRowLabel {
    enum Icon {
        case symbol(String)
        case favicon(NSImage)
        case emoji(String)
    }

    let icon: Icon
    let title: String
    let subtitle: String
    let badge: String
}

/// The command bar of one window: what was typed, the ranked results and the selected
/// row. Each change of the query gathers this window's open tabs, the other profiles'
/// open tabs and the shown profile's archived tabs, bookmarks and history, and ranks them
/// (`CommandBarRanker`). The window controller carries out the chosen result.
final class CommandBarModel: ObservableObject {
    let mode: CommandBarMode
    /// The tab ⌘L edits (nil for ⌘T).
    let editedTabID: String?
    /// Tabs left out of the results (those of the split an empty pane is added to).
    private let excludedTabIDs: Set<String>

    @Published var query: String {
        didSet { if query != oldValue { refresh() } }
    }
    @Published private(set) var items: [CommandBarItem] = []
    @Published var selectedIndex = 0

    /// A result was chosen (Return or a click).
    var onChoose: ((CommandBarItem) -> Void)?
    /// Esc.
    var onCancel: (() -> Void)?

    static let archivedCandidates = 20
    static let bookmarkCandidates = 20
    static let historyCandidates = 100

    private let session: WindowSession
    private let commands: [CommandBarCommand]

    /// `editing` is the selected tab for ⌘L, nil for ⌘T.
    init(session: WindowSession, mode: CommandBarMode, editing: TabViewModel?, excludedTabIDs: Set<String> = [], commands: [CommandBarCommand]) {
        self.session = session
        self.commands = commands
        self.mode = mode
        editedTabID = editing?.id
        self.excludedTabIDs = excludedTabIDs
        let url = editing?.url ?? ""
        query = url == "about:blank" ? "" : InternalPage(url: url)?.url ?? url
        refresh()
    }

    func moveSelection(by offset: Int) {
        guard !items.isEmpty else { return }
        selectedIndex = min(max(selectedIndex + offset, 0), items.count - 1)
    }

    func chooseSelected() {
        choose(at: selectedIndex)
    }

    func choose(at index: Int) {
        guard items.indices.contains(index) else { return }
        onChoose?(items[index])
    }

    func cancel() {
        onCancel?()
    }

    func label(for item: CommandBarItem) -> CommandBarRowLabel {
        switch item {
        case .command(let command):
            return CommandBarRowLabel(icon: .symbol(Self.symbol(forCommand: command.id)), title: command.title,
                                      subtitle: "", badge: command.shortcut)
        case .openTab(let tab):
            let address = CommandBarRanker.displayURL(tab.url)
            if tab.profileID == session.current.profileRecord.id {
                let favicon = session.current.model(tab.id)?.favicon
                return CommandBarRowLabel(icon: favicon.map { .favicon($0) } ?? .symbol("globe"),
                                          title: tab.displayTitle, subtitle: address, badge: "Switch to Tab")
            }
            let profile = session.profiles.profile(tab.profileID)
            return CommandBarRowLabel(icon: profile.map(Self.icon(of:)) ?? .emoji("•"), title: tab.displayTitle,
                                      subtitle: address, badge: profile?.name ?? "Other Profile")
        case .archivedTab(let tab):
            return CommandBarRowLabel(icon: .symbol("archivebox"), title: tab.displayTitle,
                                      subtitle: CommandBarRanker.displayURL(tab.url), badge: "Archived")
        case .bookmark(let bookmark):
            let address = CommandBarRanker.displayURL(bookmark.url)
            return CommandBarRowLabel(icon: .symbol("bookmark"), title: bookmark.title.isEmpty ? address : bookmark.title,
                                      subtitle: address, badge: "Bookmark")
        case .history(let entry):
            let address = CommandBarRanker.displayURL(entry.url)
            return CommandBarRowLabel(icon: .symbol("clock"), title: entry.title.isEmpty ? address : entry.title,
                                      subtitle: address, badge: "")
        case .go(let url):
            return CommandBarRowLabel(icon: .symbol("arrow.up.right"),
                                      title: "Go to \(CommandBarRanker.displayURL(url.absoluteString))",
                                      subtitle: "", badge: mode == .newTab ? "New Tab" : "")
        case .search(let query, _):
            return CommandBarRowLabel(icon: .symbol("magnifyingglass"),
                                      title: "Search \(SearchSettings.shared.engine.displayName) for “\(query)”",
                                      subtitle: "", badge: "")
        }
    }

    // MARK: Private

    private func refresh() {
        let state = session.current
        let profileID = state.profileRecord.id
        let store = session.profiles.store
        var sources = CommandBarSources()
        sources.currentProfileTabs = state.list.all
        sources.excludedTabIDs = excludedTabIDs.union(editedTabID.map { [$0] } ?? [])
        sources.commands = commands
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            sources.otherProfileTabs = otherProfileTabs()
            do {
                sources.archivedTabs = try store.searchArchivedTabs(
                    profileID: profileID, query: trimmed, limit: Self.archivedCandidates
                )
                sources.bookmarks = try store.bookmarks.search(
                    profileID: profileID, query: trimmed, limit: Self.bookmarkCandidates
                )
                sources.history = try store.history.search(
                    profileID: profileID, query: trimmed, limit: Self.historyCandidates
                )
            } catch {
                NSLog("Usun: the command bar could not search: %@", "\(error)")
            }
        }
        items = CommandBarRanker(resolver: SearchSettings.shared.resolver).results(for: query, in: sources, now: Date())
        selectedIndex = 0
    }

    /// Every other profile's open tabs: live, if this window has shown that profile;
    /// otherwise as saved.
    private func otherProfileTabs() -> [TabRecord] {
        let currentID = session.current.profileRecord.id
        return session.profiles.profiles.filter { $0.id != currentID }.flatMap { profile -> [TabRecord] in
            if let state = session.states[profile.id] { return state.list.all }
            return (try? session.profiles.store.openTabs(profileID: profile.id)) ?? []
        }
    }

    /// A profile's icon as a row icon: its emoji, its SF Symbol, or the first letter of its
    /// name (drawn as text, like an emoji).
    static func icon(of profile: ProfileRecord) -> CommandBarRowLabel.Icon {
        switch ProfileIcon(stored: profile.icon) {
        case .emoji(let emoji): return .emoji(emoji)
        case .symbol(let name): return .symbol(name)
        case .letter:
            let letter = profile.name.trimmingCharacters(in: .whitespaces).prefix(1).uppercased()
            return .emoji(letter.isEmpty ? "•" : letter)
        }
    }

    private static func symbol(forCommand id: String) -> String {
        switch id {
        case CommandBarCommandID.newProfile: "person.crop.circle.badge.plus"
        case CommandBarCommandID.toggleSidebar: "sidebar.left"
        case CommandBarCommandID.copyURL: "link"
        case CommandBarCommandID.archiveTab: "archivebox"
        case CommandBarCommandID.bookmark: "bookmark"
        case CommandBarCommandID.clearHistory: "clock.arrow.circlepath"
        case CommandBarCommandID.siteBlocking: "shield.lefthalf.filled"
        default: "command"
        }
    }
}
