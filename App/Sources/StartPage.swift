import AppKit
import SwiftUI
import UsunCore

/// Where the start page gets its sites and what its search bar does (the window).
@MainActor
protocol StartPageProvider: AnyObject {
    /// The current Profile's most visited sites, with their saved icons.
    func startPageSites() -> [StartPageSite]
    /// The current Profile's history matching what is typed in the search field.
    func startPageSuggestions(for query: String) -> [HistoryEntry]
}

struct StartPageSite: Identifiable {
    let site: TopSite
    let icon: NSImage?
    var id: String { site.host }
}

@MainActor
final class StartPageModel: ObservableObject {
    @Published var sites: [StartPageSite] = []
    /// What is typed in the search field.
    @Published var query = "" { didSet { if query != oldValue { suggest() } } }
    @Published private(set) var suggestions: [HistoryEntry] = []
    /// The highlighted row: 0 is the first (what Enter does with the text), 1… the suggestions.
    @Published var highlighted = 0
    /// Bumped to put the keyboard in the search field (a blank tab shown, ⌘L).
    @Published private(set) var focusRequest = 0
    /// Bumped when the user called on the field (the sidebar's address, ⌘L): it jiggles.
    @Published private(set) var nudgeRequest = 0
    weak var provider: StartPageProvider?
    /// Opens an address in the blank tab.
    var onOpen: ((String) -> Void)?

    func refresh() { sites = provider?.startPageSites() ?? [] }
    func focus(nudge: Bool = false) {
        focusRequest += 1
        if nudge { nudgeRequest += 1 }
    }

    var resolver: AddressResolver { SearchSettings.shared.resolver }
    var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// The first row's words: what Enter does with the text.
    var firstRowTitle: String {
        resolver.isAddress(trimmed) ? "Open \(trimmed)" : "Search for “\(trimmed)”"
    }
    var rowCount: Int { trimmed.isEmpty ? 0 : 1 + suggestions.count }

    func move(_ offset: Int) {
        guard rowCount > 0 else { return }
        highlighted = (highlighted + offset + rowCount) % rowCount
    }

    /// Enter: the highlighted suggestion, else the text as an address or a search.
    func submit() {
        if highlighted > 0, highlighted - 1 < suggestions.count {
            open(suggestions[highlighted - 1].url)
        } else if let url = resolver.resolve(query) {
            open(url.absoluteString)
        }
    }

    func open(_ url: String) {
        onOpen?(url)
        query = ""
    }

    private func suggest() {
        highlighted = 0
        suggestions = trimmed.isEmpty ? [] : Array((provider?.startPageSuggestions(for: trimmed) ?? []).prefix(6))
    }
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
                    Text(Self.greeting(at: context.date))
                        .font(Theme.display(46)).foregroundColor(Theme.foreground)
                        .shadow(color: Theme.cosmicViolet.opacity(0.45), radius: 30)
                    Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(Theme.ui(16)).foregroundColor(Theme.muted).padding(.top, 8)
                    StartSearchField(model: model).padding(.top, 34).zIndex(1)
                    sites.padding(.top, 40)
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

/// The start page's search field: type, then Enter opens the address or searches; the
/// Profile's history comes up underneath as you type (↑↓ to pick, Esc to clear).
private struct StartSearchField: View {
    @ObservedObject var model: StartPageModel
    @FocusState private var focused: Bool
    @State private var hovered = false
    /// Bumped when the field is called on (the sidebar's address, ⌘L): it jiggles and glows.
    @State private var nudges = 0
    @State private var pulse = false

    var body: some View {
        let lit = focused || hovered
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .medium))
                .foregroundColor(lit ? Theme.astralBlue : Theme.muted)
            TextField("", text: $model.query, prompt: Text("Search or enter address").foregroundColor(Theme.muted))
                .textFieldStyle(.plain)
                .font(Theme.ui(16.5)).foregroundColor(Theme.foreground)
                .focused($focused)
                .onSubmit { model.submit() }
                .onKeyPress(.downArrow) { model.move(1); return .handled }
                .onKeyPress(.upArrow) { model.move(-1); return .handled }
                .onExitCommand { if model.query.isEmpty { focused = false } else { model.query = "" } }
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
        .onTapGesture { focused = true }
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.15), value: lit)
        // The rows hang below the field, over the sites, without moving anything.
        .overlay(alignment: .top) {
            if focused, model.rowCount > 0 { rows.offset(y: 64) }
        }
        .onChange(of: model.focusRequest) { focused = true }
        .onChange(of: model.nudgeRequest) {
            guard !Theme.reduceMotion else { return }
            pulse = false
            withAnimation(.linear(duration: 0.45)) { nudges += 1 }
            withAnimation(.easeOut(duration: 0.7)) { pulse = true }
        }
    }

    private var rows: some View {
        VStack(spacing: 2) {
            row(index: 0, icon: model.resolver.isAddress(model.trimmed) ? "globe" : "magnifyingglass",
                title: model.firstRowTitle, detail: nil) { model.submit() }
            ForEach(Array(model.suggestions.enumerated()), id: \.offset) { offset, entry in
                row(index: offset + 1, icon: "clock.arrow.circlepath",
                    title: entry.title.isEmpty ? CommandBarRanker.displayURL(entry.url) : entry.title,
                    detail: CommandBarRanker.displayURL(entry.url)) { model.open(entry.url) }
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.panel.opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.45), radius: 30, y: 14)
    }

    private func row(index: Int, icon: String, title: String, detail: String?, action: @escaping () -> Void) -> some View {
        let on = model.highlighted == index
        return Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium))
                    .foregroundColor(on ? Theme.astralBlue : Theme.muted).frame(width: 20)
                Text(title).font(Theme.ui(14.5)).foregroundColor(Theme.foreground).lineLimit(1)
                if let detail {
                    Text(detail).font(Theme.ui(12.5)).foregroundColor(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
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
