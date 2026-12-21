import AppKit
import SwiftUI
import UsunCore

/// Where the start page gets its sites and what its search bar does (the window).
@MainActor
protocol StartPageProvider: AnyObject {
    /// The current Profile's most visited sites, with their saved icons.
    func startPageSites() -> [StartPageSite]
    /// The search bar: the command bar for the selected (blank) tab.
    func startPageSearch()
}

struct StartPageSite: Identifiable {
    let site: TopSite
    let icon: NSImage?
    var id: String { site.host }
}

@MainActor
final class StartPageModel: ObservableObject {
    @Published var sites: [StartPageSite] = []
    weak var provider: StartPageProvider?
    /// Opens a site in the blank tab.
    var onOpen: ((String) -> Void)?

    func refresh() { sites = provider?.startPageSites() ?? [] }
}

/// What a blank tab shows: the welcome's starfield and planet rim, a greeting, a search
/// bar (the command bar) and the Profile's most visited sites.
struct StartPageView: View {
    @ObservedObject var model: StartPageModel
    @State private var searchHovered = false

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
                    searchBar.padding(.top, 34)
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

    private var searchBar: some View {
        Button { model.provider?.startPageSearch() } label: {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .medium))
                    .foregroundColor(searchHovered ? Theme.astralBlue : Theme.muted)
                Text("Search or enter address").font(Theme.ui(16.5)).foregroundColor(Theme.muted)
                Spacer()
                Text("⌘L").font(Theme.ui(12.5, .medium)).foregroundColor(Theme.muted)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08)))
            }
            .padding(.horizontal, 22)
            .frame(height: 56)
            .background(Capsule().fill(Color.white.opacity(searchHovered ? 0.10 : 0.06)))
            .overlay(Capsule().strokeBorder(searchHovered
                ? AnyShapeStyle(LinearGradient(colors: [Theme.astralBlue.opacity(0.7), Theme.cosmicViolet.opacity(0.7)],
                                               startPoint: .leading, endPoint: .trailing))
                : AnyShapeStyle(Color.white.opacity(0.14)), lineWidth: 1))
            .shadow(color: Theme.astralBlue.opacity(searchHovered ? 0.25 : 0), radius: 20)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { searchHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: searchHovered)
        .accessibilityLabel("Search or enter address")
    }

    @ViewBuilder private var sites: some View {
        if model.sites.isEmpty {
            Text("Sites you visit often will show up here.")
                .font(Theme.ui(13.5)).foregroundColor(Theme.muted.opacity(0.8))
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(118), spacing: 14), count: 4), spacing: 14) {
                ForEach(model.sites) { site in
                    SiteTile(site: site) { model.onOpen?(site.site.url) }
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
