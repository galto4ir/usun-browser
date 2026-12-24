import AppKit
import SwiftUI
import UsunCore

/// Where the start page gets its sites and what its search bar does (the window).
@MainActor
protocol StartPageProvider: AnyObject {
    /// An incognito window: the page says what is kept instead of greeting.
    var startPageIsIncognito: Bool { get }
    /// The current Profile's most visited sites, with their saved icons.
    func startPageSites() -> [StartPageSite]
    /// What the current Profile has for the text typed: its tabs and links, bookmarks,
    /// history, and the address or search itself.
    func startPageResults(for query: String, completes: Bool) -> [CommandBarItem]
    func startPageLabel(for item: CommandBarItem) -> CommandBarRowLabel
    func startPageCompletion(of query: String, for item: CommandBarItem, fillsIn: Bool) -> SearchCompletion
    /// A result was chosen in the start page over tab `tabID` (nil: the window has no tabs).
    func startPageChose(_ item: CommandBarItem, tabID: String?)
}

struct StartPageSite: Identifiable {
    let site: TopSite
    let icon: NSImage?
    var id: String { site.host }
}

final class StartPageModel: SearchFieldModel {
    @Published var sites: [StartPageSite] = []
    /// What is typed in the search field.
    @Published private(set) var query = ""
    /// The best results; the first is what Enter does unless another is picked.
    @Published private(set) var items: [CommandBarItem] = []
    @Published var highlighted = 0
    /// Bumped to put the keyboard in the search field (a blank tab shown, ⌘L).
    @Published private(set) var focusRequest = 0
    /// Bumped when the user called on the field (the sidebar's address, ⌘L): it jiggles.
    @Published private(set) var nudgeRequest = 0
    weak var provider: StartPageProvider?
    /// The blank tab the page is shown over (nil: the window has no tabs).
    var tabID: String?
    /// Opens an address in the blank tab.
    var onOpen: ((String) -> Void)?
    private var fillsIn = false
    static let maxRows = 7

    var isIncognito: Bool { MainActor.assumeIsolated { provider?.startPageIsIncognito ?? false } }

    func refresh() { sites = MainActor.assumeIsolated { provider?.startPageSites() } ?? [] }
    func focus(nudge: Bool = false) {
        focusRequest += 1
        if nudge { nudgeRequest += 1 }
    }

    var completion: SearchCompletion {
        guard items.indices.contains(highlighted) else { return SearchCompletion() }
        return MainActor.assumeIsolated {
            provider?.startPageCompletion(of: query, for: items[highlighted], fillsIn: fillsIn)
        } ?? SearchCompletion()
    }

    func label(for item: CommandBarItem) -> CommandBarRowLabel? {
        MainActor.assumeIsolated { provider?.startPageLabel(for: item) }
    }

    func type(_ text: String, completes: Bool) {
        fillsIn = completes
        query = text
        let isBlank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let results = isBlank ? [] : MainActor.assumeIsolated {
            provider?.startPageResults(for: text, completes: completes)
        } ?? []
        items = Array(results.prefix(Self.maxRows))
        highlighted = 0
    }

    func moveSelection(by offset: Int) {
        guard !items.isEmpty else { return }
        fillsIn = true
        highlighted = (highlighted + offset + items.count) % items.count
    }

    /// Enter: the highlighted row.
    func chooseSelected() {
        guard items.indices.contains(highlighted) else { return }
        choose(items[highlighted])
    }

    func choose(_ item: CommandBarItem) {
        clear()
        MainActor.assumeIsolated { provider?.startPageChose(item, tabID: tabID) }
    }

    func open(_ url: String) {
        clear()
        onOpen?(url)
    }

    /// Esc clears the text; with none, the field lets go of the keyboard.
    func cancel() {
        if query.isEmpty { NSApp.keyWindow?.makeFirstResponder(nil) } else { clear() }
    }

    private func clear() { type("", completes: false) }
}

/// What a blank tab shows: the welcome's starfield and planet rim, a greeting, a search
/// bar (the command bar) and the Profile's most visited sites.
struct StartPageView: View {
    @ObservedObject var model: StartPageModel

    var body: some View {
        ZStack {
            WelcomeCardBackground()
            TimelineView(.everyMinute) { context in
                VStack(spacing: 0) {
                    let incognito = model.isIncognito
                    Text(incognito ? "Incognito" : Self.greeting(at: context.date))
                        .font(Theme.display(46)).foregroundColor(Theme.foreground)
                        .shadow(color: Theme.cosmicViolet.opacity(0.45), radius: 30)
                    Text(incognito ? "Usun forgets this session when you close its last window."
                        : context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(Theme.ui(16)).foregroundColor(Theme.muted).padding(.top, 8)
                    StartSearchField(model: model).padding(.top, 34).zIndex(1)
                    if incognito { IncognitoNotes().padding(.top, 40) } else { sites.padding(.top, 40) }
                }
                .frame(maxWidth: 640)
                .padding(.horizontal, 40)
                .padding(.bottom, 60)
            }
        }
        .environment(\.colorScheme, .dark)
        .onAppear { model.refresh() }
    }

    @ViewBuilder private var sites: some View {
        if model.sites.isEmpty {
            Text("Sites you visit often will show up here.")
                .font(Theme.ui(13.5)).foregroundColor(Theme.muted.opacity(0.8))
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(118), spacing: 14), count: 4), spacing: 14) {
                ForEach(model.sites) { site in
                    SiteTile(site: site) { model.open(site.site.url) }
                }
            }
        }
    }

    static func greeting(at date: Date) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        case 18..<23: return "Good evening"
        default: return "Hello, night owl"
        }
    }
}

/// What an incognito window forgets, what stays, and who can still see it.
private struct IncognitoNotes: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            note("eraser", "Forgotten", "History, cookies, logins, site data and permissions.")
            note("arrow.down.circle", "Kept", "Files you download and screenshots you save.")
            note("eye", "Still visible", "Websites, your network and your internet provider can see what you do.")
        }
        .frame(maxWidth: 460, alignment: .leading)
    }

    private func note(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 14)).foregroundColor(Theme.muted).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.ui(14, .medium)).foregroundColor(Theme.foreground)
                Text(text).font(Theme.ui(13.5)).foregroundColor(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct SiteTile: View {
    let site: StartPageSite
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: open) {
            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.92))
                    if let icon = site.icon {
                        Image(nsImage: icon).resizable().interpolation(.high).frame(width: 28, height: 28)
                    } else {
                        Text(String(site.site.title.prefix(1)).uppercased())
                            .font(Theme.display(22)).foregroundColor(Theme.background)
                    }
                }
                .frame(width: 52, height: 52)
                .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                Text(site.site.title).font(Theme.ui(12.5)).foregroundColor(hovered ? Theme.foreground : Theme.muted)
                    .lineLimit(1).truncationMode(.tail)
            }
            .padding(.vertical, 14).padding(.horizontal, 8)
            .frame(width: 118)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(hovered ? 0.07 : 0)))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.15), value: hovered)
        .help(site.site.url)
    }
}

/// The start page's search field: the best match is filled in as you type and Enter opens
/// it; the Profile's tabs, links, bookmarks and history come up underneath (↑↓ to pick, Esc
/// to clear).
private struct StartSearchField: View {
    @ObservedObject var model: StartPageModel
    @State private var focused = false
    /// Clicks beside the text (the icon, the edges): they focus the field too.
    @State private var clicks = 0
    @State private var hovered = false
    /// Bumped when the field is called on (the sidebar's address, ⌘L): it jiggles and glows.
    @State private var nudges = 0
    @State private var pulse = false

    var body: some View {
        let lit = focused || hovered
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .medium))
                .foregroundColor(lit ? Theme.astralBlue : Theme.muted)
            CompletingSearchField(model: model, placeholder: "Search or enter address", fontSize: 16.5,
                                  focusRequest: model.focusRequest + clicks) { focused = $0 }
            if !focused {
                Text("⌘L").font(Theme.ui(12.5, .medium)).foregroundColor(Theme.muted)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08)))
            }
        }
        .padding(.horizontal, 22)
        .frame(height: 56)
        .background(Capsule().fill(Color.white.opacity(lit ? 0.10 : 0.06)))
        .overlay(Capsule().strokeBorder(lit
            ? AnyShapeStyle(LinearGradient(colors: [Theme.astralBlue.opacity(0.7), Theme.cosmicViolet.opacity(0.7)],
                                           startPoint: .leading, endPoint: .trailing))
            : AnyShapeStyle(Color.white.opacity(0.14)), lineWidth: 1))
        .shadow(color: Theme.astralBlue.opacity(focused ? 0.3 : hovered ? 0.2 : 0), radius: 22)
        .contentShape(Capsule())
        // The glow ring that swells and fades when the field is called on.
        .overlay(Capsule().stroke(Theme.signature, lineWidth: 2)
            .scaleEffect(pulse ? 1.06 : 1).opacity(pulse ? 0 : (nudges > 0 ? 0.9 : 0))
            .allowsHitTesting(false))
        .modifier(Jiggle(shakes: CGFloat(nudges)))
        .onTapGesture { clicks += 1 }
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.15), value: lit)
        // The rows hang below the field, over the sites, without moving anything.
        .overlay(alignment: .top) {
            if focused, !model.items.isEmpty { rows.offset(y: 64) }
        }
        .onChange(of: model.nudgeRequest) {
            guard !Theme.reduceMotion else { return }
            pulse = false
            withAnimation(.linear(duration: 0.45)) { nudges += 1 }
            withAnimation(.easeOut(duration: 0.7)) { pulse = true }
        }
    }

    private var rows: some View {
        VStack(spacing: 2) {
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                if let label = model.label(for: item) {
                    row(index: index, label: label) { model.choose(item) }
                }
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.panel.opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.45), radius: 30, y: 14)
    }

    @ViewBuilder private func icon(_ icon: CommandBarRowLabel.Icon, on: Bool) -> some View {
        switch icon {
        case .symbol(let name):
            Image(systemName: name).font(.system(size: 14, weight: .medium))
                .foregroundColor(on ? Theme.astralBlue : Theme.muted)
        case .favicon(let image):
            Image(nsImage: image).resizable().interpolation(.high).frame(width: 16, height: 16)
        case .emoji(let emoji):
            Text(emoji).font(.system(size: 14))
        }
    }

    private func row(index: Int, label: CommandBarRowLabel, action: @escaping () -> Void) -> some View {
        let on = model.highlighted == index
        return Button(action: action) {
            HStack(spacing: 12) {
                icon(label.icon, on: on).frame(width: 20)
                Text(label.title).font(Theme.ui(14.5)).foregroundColor(Theme.foreground).lineLimit(1)
                if !label.subtitle.isEmpty, label.subtitle != label.title {
                    Text(label.subtitle).font(Theme.ui(12.5)).foregroundColor(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                if !label.badge.isEmpty {
                    Text(label.badge).font(Theme.ui(12)).foregroundColor(Theme.muted).lineLimit(1).fixedSize()
                }
                if on { Image(systemName: "return").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.muted) }
            }
            .padding(.horizontal, 14).frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(on ? Theme.astralBlue.opacity(0.16) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { model.highlighted = index } }
    }
}

/// A quick side-to-side jiggle, once per whole step of `shakes`.
private struct Jiggle: GeometryEffect {
    var shakes: CGFloat
    var animatableData: CGFloat {
        get { shakes }
        set { shakes = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        // Three swings that die away within each step.
        let progress = shakes - shakes.rounded(.down)
        let offset = sin(progress * .pi * 6) * 7 * (1 - progress)
        return ProjectionTransform(CGAffineTransform(translationX: offset, y: 0))
    }
}
