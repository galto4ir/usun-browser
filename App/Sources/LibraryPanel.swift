import QuickLookThumbnailing
import SwiftUI
import UsunCore

/// Whether a window's Library is open, and which part it shows.
@MainActor
final class LibraryModel: ObservableObject {
    enum Part: String, CaseIterable {
        case media = "Media", downloads = "Downloads", suggest = "Suggest"

        var symbol: String {
            switch self {
            case .media: "photo.on.rectangle.angled"
            case .downloads: "arrow.down.circle"
            case .suggest: "lightbulb"
            }
        }
    }

    @Published private(set) var isOpen = false
    @Published var part: Part = .downloads {
        didSet { if part == .suggest { loadSuggestPage() } }
    }
    @Published var query = ""
    @Published var kind: DownloadsLibrary.Kind = .all
    let suggest = SuggestPage()
    /// The window's current profile: the Suggest page runs in it.
    var profile: (() -> UBProfileContext?)?

    // MARK: Hover list

    /// The newest downloads shown above the Library button while it is hovered (as in Arc).
    @Published private(set) var peeking = false
    private var overButton = false
    private var overPeek = false
    private var peekTimer: Timer?

    /// The pointer entered or left the Library button.
    func hoverButton(_ inside: Bool) {
        overButton = inside
        updatePeek(delay: inside ? 0.25 : 0.3)
    }

    /// The pointer entered or left the hover list (it stays while the pointer is on it).
    func hoverPeek(_ inside: Bool) {
        overPeek = inside
        updatePeek(delay: 0.3)
    }

    func endPeek() {
        peekTimer?.invalidate()
        overButton = false
        overPeek = false
        peeking = false
    }

    private func updatePeek(delay: TimeInterval) {
        peekTimer?.invalidate()
        let wanted = (overButton || overPeek) && !isOpen
        guard wanted != peeking else { return }
        peekTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let still = (self.overButton || self.overPeek) && !self.isOpen
                if still { DownloadManager.shared.ensureWatching() }
                self.peeking = still
            }
        }
    }

    func open(_ part: Part? = nil) {
        endPeek()
        if let part { self.part = part }
        isOpen = true
        DownloadManager.shared.ensureWatching()
        DownloadManager.shared.markSeen()
        if self.part == .suggest { loadSuggestPage() }
    }

    func close() {
        isOpen = false
        suggest.close()
        if part == .suggest { part = .downloads }
    }

    func toggle() { isOpen ? close() : open() }

    func show(_ part: Part) {
        if part != self.part { query = ""; kind = .all }
        self.part = part
    }

    private func loadSuggestPage() {
        guard isOpen, let profile = profile?() else { return }
        suggest.load(profile: profile)
    }
}

/// The Library over the whole sidebar, laid out as Arc's: a column of sections (Media,
/// Downloads) with Back and Suggest at its foot, and the chosen section beside it. The
/// sidebar is wider while it is open (`SidebarWidth.library`).
struct LibraryPanel: View {
    @ObservedObject var model: LibraryModel
    @ObservedObject var downloads: DownloadManager = .shared
    @Environment(\.themePalette) private var palette

    var body: some View {
        HStack(spacing: 0) {
            rail
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .onExitCommand { model.close() }
        .onChange(of: downloads.hasUnseenFinished) { _, unseen in
            if unseen { downloads.markSeen() }  // seen as it happens
        }
    }

    // MARK: Rail

    private var rail: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)
            RailTile(part: .media, selected: model.part == .media) { select(.media) }
            RailTile(part: .downloads, selected: model.part == .downloads) { select(.downloads) }
            Spacer(minLength: 0)
            HoverIconButton(systemName: "arrow.left", help: "Back to tabs (Esc)") { model.close() }
                .padding(.bottom, 10)
        }
        .frame(width: 96)
    }

    private func select(_ part: LibraryModel.Part) {
        withAnimation(Theme.crossFade) { model.show(part) }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch model.part {
        case .suggest:
            SuggestPanel(page: model.suggest)
        case .media, .downloads:
            VStack(spacing: 6) {
                searchRow
                if downloads.accessDenied {
                    accessMessage
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            if model.part == .downloads { downloadsContent } else { mediaContent }
                        }
                        .padding(.bottom, 10)
                    }
                }
                // Fixed under the list.
                SuggestBar { select(.suggest) }
                    .padding(.bottom, 8)
            }
            .padding(.trailing, 8)
            .padding(.top, 4)
        }
    }

    private var filterKinds: [DownloadsLibrary.Kind] {
        model.part == .media ? [.all, .images, .videos] : DownloadsLibrary.Kind.allCases
    }

    private var searchRow: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium))
                    .foregroundColor(palette.tertiaryText.color)
                TextField(model.part == .media ? "Search Media…" : "Search Downloads…", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(Theme.ui(13))
                    .foregroundColor(palette.primaryText.color)
                if !model.query.isEmpty {
                    Button { model.query = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(palette.tertiaryText.color)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.hover.color))
            Menu {
                Picker("Show", selection: $model.kind) {
                    ForEach(filterKinds, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: model.kind == .all
                          ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                        .font(.system(size: 12, weight: .medium))
                    Text(model.kind == .all ? "Filter" : model.kind.title)
                        .font(Theme.ui(12, .medium))
                }
                .padding(.horizontal, 9)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.hover.color))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundColor(model.kind == .all ? palette.secondaryText.color : palette.primaryText.color)
            .help("Filter: \(model.kind.title)")
        }
    }

    private var accessMessage: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "lock.fill").font(.system(size: 22)).foregroundColor(palette.secondaryText.color)
            Text("Usun can't read your Downloads folder")
                .font(Theme.ui(13, .semibold)).foregroundColor(palette.primaryText.color)
                .multilineTextAlignment(.center)
            Text("Allow it in System Settings › Privacy & Security › Files & Folders.")
                .font(Theme.ui(12)).foregroundColor(palette.secondaryText.color)
                .multilineTextAlignment(.center)
            Button("Open System Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                    NSWorkspace.shared.open(url)
                }
            }
            Button("Try Again") { downloads.reload() }.buttonStyle(.plain)
                .font(Theme.ui(12, .medium)).foregroundColor(palette.secondaryText.color)
            Spacer()
        }
        .padding(.horizontal, 12)
    }

    // MARK: Downloads

    @ViewBuilder private var downloadsContent: some View {
        if !downloads.active.isEmpty {
            sectionTitle("Downloading")
            ForEach(downloads.active) { download in
                ActiveDownloadRow(download: download)
            }
        }
        let shown = DownloadsLibrary.filter(downloads.files, kind: model.kind, query: model.query)
        if shown.isEmpty, downloads.active.isEmpty {
            emptyMessage(model.query.isEmpty && model.kind == .all ? "No downloads yet" : "Nothing matches")
        }
        ForEach(DownloadsLibrary.sections(shown, now: Date())) { section in
            sectionTitle(section.title)
            ForEach(section.files) { file in
                FileRow(file: file, subtitle: downloads.subtitles[file.url] ?? "")
            }
        }
    }

    // MARK: Media

    @ViewBuilder private var mediaContent: some View {
        let media = DownloadsLibrary.filter(downloads.files, kind: model.kind, query: model.query)
            .filter { !$0.isFolder && DownloadsLibrary.isMedia($0.name) }
        if media.isEmpty {
            emptyMessage(model.query.isEmpty && model.kind == .all
                         ? "Images and videos you download show here" : "Nothing matches")
        }
        ForEach(DownloadsLibrary.sections(media, now: Date())) { section in
            sectionTitle(section.title)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(section.files) { file in
                    MediaTile(file: file)
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(Theme.ui(12, .semibold))
            .foregroundColor(palette.secondaryText.color)
            .padding(.horizontal, 8)
            .padding(.top, 12)
            .padding(.bottom, 2)
    }

    private func emptyMessage(_ text: String) -> some View {
        Text(text)
            .font(Theme.ui(12))
            .foregroundColor(palette.tertiaryText.color)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
    }
}

// MARK: - Rail

/// A section in the Library's column: a large symbol over its name (as in Arc).
private struct RailTile: View {
    let part: LibraryModel.Part
    let selected: Bool
    let action: () -> Void
    @Environment(\.themePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: part.symbol)
                    .font(.system(size: 20, weight: .regular))
                    .frame(height: 24)
                Text(part.rawValue)
                    .font(Theme.ui(11, .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: 80, height: 68)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selected ? palette.selection.color : hovering ? palette.hover.color : .clear))
            .scaleEffect(hovering && !selected && !reduceMotion ? 1.03 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundColor(selected || hovering ? palette.primaryText.color : palette.secondaryText.color)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: hovering)
        .onHover { hovering = $0 }
    }
}

/// Fixed under the Downloads and Media lists: a small night sky in the USUN look (stars, a
/// planet's glowing rim), a sparkle badge, "Have an idea?" and a gradient arrow; opens the
/// Suggest page. Lifts and glows under the pointer, and the arrow slides on.
private struct SuggestBar: View {
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    private static let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Theme.signature, lineWidth: 1).opacity(hovering ? 1 : 0.7))
                    Image(systemName: "sparkles")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.signature)
                        .shadow(color: Theme.astralBlue.opacity(hovering ? 0.9 : 0.5), radius: hovering ? 6 : 3)
                        .scaleEffect(hovering && !reduceMotion ? 1.12 : 1)
                }
                .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Have an idea?")
                        .font(Theme.display(14))
                        .foregroundColor(Theme.foreground)
                    Text("Help shape Usun: suggest a feature")
                        .font(Theme.ui(11.5))
                        .foregroundColor(Theme.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(Theme.foreground)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Theme.signature))
                    .shadow(color: Theme.cosmicViolet.opacity(hovering ? 0.7 : 0.35), radius: hovering ? 10 : 5)
                    .offset(x: hovering && !reduceMotion ? 3 : 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            // The sky takes the card's size and stays inside its rounded shape.
            .background { SuggestSky() }
            .clipShape(Self.shape)
            .overlay(Self.shape.strokeBorder(
                LinearGradient(colors: [Theme.astralBlue.opacity(hovering ? 0.7 : 0.4), Color.white.opacity(0.08),
                                        Theme.cosmicViolet.opacity(hovering ? 0.7 : 0.4)],
                               startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
            .shadow(color: Theme.cosmicViolet.opacity(hovering ? 0.35 : 0), radius: 14, y: 4)
            .offset(y: hovering && !reduceMotion ? -1.5 : 0)
            .contentShape(Self.shape)
        }
        .buttonStyle(.plain)
        .environment(\.colorScheme, .dark)
        .animation(.spring(response: 0.3, dampingFraction: 0.65), value: hovering)
        .onHover { hovering = $0 }
        .help("Suggest a feature")
        .accessibilityLabel("Have an idea? Suggest a feature")
    }
}

/// The Suggest bar's background: deep space with a few stars and a planet's rim along the
/// bottom right.
private struct SuggestSky: View {
    var body: some View {
        GeometryReader { geo in
        let size = geo.size
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(hex: 0x0B1230), Color(hex: 0x161C52)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Canvas { context, size in
                var seed: UInt64 = 7
                func next() -> Double {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    return Double(seed >> 33) / Double(1 << 31)
                }
                for _ in 0..<26 {
                    let x = next() * size.width, y = next() * size.height, z = next()
                    let r = 0.4 + z * 0.7
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r * 2, height: r * 2)),
                                 with: .color(.white.opacity(0.15 + z * 0.45)))
                }
            }
            // A planet's rim rising at the bottom right, inside the card.
            Ellipse()
                .stroke(LinearGradient(colors: [.clear, Theme.astralBlue.opacity(0.8), Theme.cosmicViolet],
                                       startPoint: .leading, endPoint: .trailing), lineWidth: 1.2)
                .shadow(color: Theme.astralBlue.opacity(0.5), radius: 5)
                .frame(width: size.width * 0.9, height: size.height * 1.6)
                .offset(x: size.width * 0.45, y: size.height * 0.72)
        }
        .frame(width: size.width, height: size.height)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Suggest

/// The Suggest page beside the column: its title, then the web page; a message with
/// Try Again in its place when it can't be loaded.
private struct SuggestPanel: View {
    @ObservedObject var page: SuggestPage
    @Environment(\.themePalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Suggest a feature")
                .font(Theme.ui(15, .semibold))
                .foregroundColor(palette.primaryText.color)
                .padding(.leading, 4)
                .padding(.top, 8)
            ZStack(alignment: .top) {
                if page.failed {
                    unavailable
                } else if let tab = page.tab {
                    SuggestWebView(tab: tab)
                }
                if page.loading, !page.failed {
                    LoadingLine().padding(.horizontal, 10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.trailing, 8)
        .padding(.bottom, 8)
    }

    private var unavailable: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "lightbulb.slash")
                .font(.system(size: 24))
                .foregroundColor(palette.secondaryText.color)
            Text("The suggestions page isn't available right now.")
                .font(Theme.ui(13, .medium))
                .foregroundColor(palette.primaryText.color)
                .multilineTextAlignment(.center)
            Button("Try Again") { page.retry() }
            Spacer()
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.hover.color))
    }
}

/// A thin Astral Blue line sliding across while the page loads.
private struct LoadingLine: View {
    @State private var phase = false

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(Theme.astralBlue)
                .frame(width: proxy.size.width * 0.35)
                .shadow(color: Theme.astralBlue.opacity(0.8), radius: 3)
                .offset(x: phase ? proxy.size.width * 0.65 : 0)
                .onAppear {
                    withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { phase = true }
                }
        }
        .frame(height: 2)
    }
}

// MARK: - Rows

/// A running (or failed) download: icon, name, progress text and bar, its buttons.
private struct ActiveDownloadRow: View {
    let download: ActiveDownload
    @Environment(\.themePalette) private var palette
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(for: .init(filenameExtension: download.url.pathExtension) ?? .data))
                .resizable().frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 2) {
                    Text(download.name)
                        .font(Theme.ui(13, .medium)).lineLimit(1).truncationMode(.middle)
                        .foregroundColor(palette.primaryText.color)
                    Spacer(minLength: 2)
                    let manager = DownloadManager.shared
                    if download.isFailed {
                        HoverIconButton(systemName: "arrow.clockwise", help: "Retry") { manager.retry(download) }
                    } else if download.isPaused {
                        HoverIconButton(systemName: "play.fill", help: "Resume") { manager.resume(download) }
                    } else {
                        HoverIconButton(systemName: "pause.fill", help: "Pause") { manager.pause(download) }
                    }
                    HoverIconButton(systemName: "xmark", help: download.isFailed ? "Remove" : "Cancel") {
                        manager.cancel(download)
                    }
                }
                .frame(height: 20)
                ProgressBar(fraction: download.fraction, failed: download.isFailed)
                // "41% · 18.3 of 43.6 MB · 2.1 MB/s", over two lines in a narrow sidebar.
                // Wraps only between its parts, never inside "2.1 MB/s".
                Text(download.progressText.components(separatedBy: " · ")
                    .map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }
                    .joined(separator: " · "))
                    .font(Theme.ui(11)).monospacedDigit().lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundColor(download.isFailed ? Theme.red : palette.secondaryText.color)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
            .fill(hovering ? palette.hover.color : .clear))
        .onHover { hovering = $0 }
        .help(download.name)
    }
}

private struct ProgressBar: View {
    let fraction: Double?
    let failed: Bool
    @Environment(\.themePalette) private var palette
    @State private var phase = false

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(palette.hairline.color)
                if let fraction {
                    Capsule()
                        .fill(failed ? Theme.red : Theme.astralBlue)
                        .frame(width: max(3, proxy.size.width * fraction))
                        .shadow(color: (failed ? Theme.red : Theme.astralBlue).opacity(0.7), radius: 3)
                        .animation(.easeOut(duration: 0.25), value: fraction)
                } else {
                    // Unknown size: a sliding segment.
                    Capsule().fill(Theme.astralBlue)
                        .frame(width: proxy.size.width * 0.3)
                        .offset(x: phase ? proxy.size.width * 0.7 : 0)
                        .onAppear {
                            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { phase = true }
                        }
                }
            }
        }
        .frame(height: 4)
    }
}

/// A file or folder in the downloads folder: thumbnail, name, "Kind from host".
private struct FileRow: View {
    let file: DownloadsLibrary.File
    let subtitle: String
    @Environment(\.themePalette) private var palette
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            FileThumbnail(url: file.url, side: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(file.name)
                    .font(Theme.ui(13, .medium)).lineLimit(1).truncationMode(.middle)
                    .foregroundColor(palette.primaryText.color)
                Text(subtitle)
                    .font(Theme.ui(11)).lineLimit(1).truncationMode(.tail)
                    .foregroundColor(palette.secondaryText.color)
            }
            Spacer(minLength: 0)
            if hovering {
                HoverIconButton(systemName: "magnifyingglass", help: "Show in Finder") {
                    DownloadManager.shared.showInFinder(file.url)
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 46)
        .background(RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
            .fill(hovering ? palette.hover.color : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { DownloadManager.shared.open(file.url) }
        .onDrag { NSItemProvider(contentsOf: file.url) ?? NSItemProvider() }
        .contextMenu { FileMenu(url: file.url) }
        .help(file.name)
    }
}

/// An image or video in the Media grid.
private struct MediaTile: View {
    let file: DownloadsLibrary.File
    @State private var hovering = false

    var body: some View {
        // A square that the picture fills, cut to the square (a wide picture would
        // otherwise spill over its neighbours).
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay(FileThumbnail(url: file.url, side: 140, fill: true))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if DownloadsLibrary.matches(file.name, kind: .videos) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 9, weight: .bold)).foregroundColor(.white)
                        .padding(5).background(Circle().fill(.black.opacity(0.5))).padding(4)
                }
            }
            .overlay(alignment: .bottom) {
                // The name on a dark fade while hovered.
                if hovering {
                    Text(file.name)
                        .font(Theme.ui(10, .medium)).foregroundColor(.white)
                        .lineLimit(1).truncationMode(.middle)
                        .padding(.horizontal, 6).padding(.top, 14).padding(.bottom, 5)
                        .frame(maxWidth: .infinity)
                        .background(LinearGradient(colors: [.clear, .black.opacity(0.65)],
                                                   startPoint: .top, endPoint: .bottom))
                        .transition(.opacity)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(hovering ? 0.5 : 0.08), lineWidth: hovering ? 2 : 1))
            .scaleEffect(hovering ? 1.03 : 1)
            .shadow(color: .black.opacity(hovering ? 0.35 : 0), radius: 6, y: 3)
            .animation(.spring(response: 0.28, dampingFraction: 0.7), value: hovering)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture { DownloadManager.shared.open(file.url) }
            .onDrag { NSItemProvider(contentsOf: file.url) ?? NSItemProvider() }
            .contextMenu { FileMenu(url: file.url) }
            .help(file.name)
    }
}

private struct FileMenu: View {
    let url: URL

    var body: some View {
        let manager = DownloadManager.shared
        Button("Open") { manager.open(url) }
        Button("Show in Finder") { manager.showInFinder(url) }
        Button("Copy") { manager.copy(url) }
        Divider()
        Button("Move to Trash") { manager.moveToTrash(url) }
    }
}

/// A small icon button that lights up under the pointer.
struct HoverIconButton: View {
    let systemName: String
    let help: String
    let action: () -> Void
    @Environment(\.themePalette) private var palette
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hovering ? palette.hover.color : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundColor(hovering ? palette.primaryText.color : palette.secondaryText.color)
        .onHover { hovering = $0 }
        .help(help)
    }
}

// MARK: - Thumbnails

/// A file's Quick Look thumbnail (its icon until the thumbnail is ready).
struct FileThumbnail: View {
    let url: URL
    let side: CGFloat
    var fill = false
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().aspectRatio(contentMode: .fit)
            }
        }
        .frame(width: fill ? nil : side, height: fill ? nil : side)
        .frame(maxWidth: fill ? .infinity : nil, maxHeight: fill ? .infinity : nil)
        .clipped()
        .task(id: url) { image = await ThumbnailCache.shared.thumbnail(for: url, side: side) }
    }
}

@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()

    init() { cache.countLimit = 400 }

    func thumbnail(for url: URL, side: CGFloat) async -> NSImage? {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let key = "\(url.path)|\(Int(side))|\(modified?.timeIntervalSince1970 ?? 0)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side),
                                                   scale: scale, representationTypes: .thumbnail)
        guard let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
        else { return nil }
        let image = representation.nsImage
        cache.setObject(image, forKey: key)
        return image
    }
}

// MARK: - Button

/// The Library's button at the left of the profile bar: a tray, a ring around it while
/// something downloads, a dot once a download has finished unseen.
struct LibraryButton: View {
    let isOpen: Bool
    let action: () -> Void
    var onHover: (Bool) -> Void = { _ in }
    @ObservedObject var downloads: DownloadManager = .shared
    @Environment(\.themePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let lifted = hovering || isOpen
        Button(action: action) {
            ZStack {
                if downloads.isDownloading {
                    Circle().stroke(palette.hairline.color, lineWidth: 2)
                        .frame(width: 21, height: 21)
                    Circle()
                        .trim(from: 0, to: downloads.overallFraction ?? 0.25)
                        .stroke(Theme.astralBlue, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 21, height: 21)
                        .animation(.easeOut(duration: 0.25), value: downloads.overallFraction)
                    Image(systemName: "arrow.down")
                        .font(.system(size: 9, weight: .bold))
                } else {
                    LibraryBoxIcon(lifted: lifted && !reduceMotion, glowing: lifted)
                }
            }
            .frame(width: 24, height: 22)
            .overlay(alignment: .topTrailing) {
                if downloads.hasUnseenFinished, !downloads.isDownloading {
                    Circle().fill(Theme.astralBlue).frame(width: 6, height: 6)
                        .shadow(color: Theme.astralBlue.opacity(0.8), radius: 3)
                        .offset(x: -2, y: 2)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(lifted ? palette.hover.color : .clear)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Theme.astralBlue.opacity(lifted ? 0.35 : 0), lineWidth: 0.5))
                    .shadow(color: Theme.astralBlue.opacity(lifted ? 0.35 : 0), radius: 6))
            .scaleEffect(hovering && !reduceMotion ? 1.06 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundColor(lifted ? palette.primaryText.color : palette.secondaryText.color)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.55),
                   value: lifted)
        .onHover { hovering = $0; onHover($0) }
        .help(downloads.isDownloading ? "Library: downloading…" : "Library (⇧⌘J)")
    }
}

/// The Library's box: a sparkle and a photo sit in an open box; on hover they pop up out
/// of it, tilted, with a soft Astral Blue glow behind them.
private struct LibraryBoxIcon: View {
    let lifted: Bool
    let glowing: Bool

    var body: some View {
        ZStack {
            // Glow behind the contents.
            Circle()
                .fill(RadialGradient(colors: [Theme.astralBlue.opacity(0.55), .clear],
                                     center: .center, startRadius: 0, endRadius: 9))
                .frame(width: 18, height: 18)
                .offset(y: -3)
                .opacity(glowing ? 1 : 0)
            // Contents: a photo and a sparkle, half inside the box.
            RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                .stroke(lineWidth: 1.2)
                .frame(width: 6, height: 5)
                .rotationEffect(.degrees(lifted ? -24 : -10))
                .offset(x: lifted ? -3.5 : -2, y: lifted ? -6 : -1.5)
            Image(systemName: "sparkle")
                .font(.system(size: lifted ? 8 : 6.5, weight: .bold))
                .rotationEffect(.degrees(lifted ? 20 : 0))
                .offset(x: lifted ? 3.5 : 2, y: lifted ? -7.5 : -2)
                .foregroundColor(glowing ? Theme.astralBlue : nil)
                .shadow(color: Theme.astralBlue.opacity(glowing ? 0.9 : 0), radius: 2.5)
            // The box, in front of its contents, with its handle slot.
            ZStack {
                RoundedRectangle(cornerRadius: 2.2, style: .continuous)
                    .fill(.foreground)
                Capsule()
                    .fill(Color.black)
                    .frame(width: 4.5, height: 1.4)
                    .offset(y: -1)
                    .blendMode(.destinationOut)
            }
            .compositingGroup()
            .frame(width: 12, height: 7.5)
            .scaleEffect(x: lifted ? 1.05 : 1, y: lifted ? 0.94 : 1, anchor: .bottom)
            .offset(y: 3.5)
        }
        .frame(width: 18, height: 18)
    }
}

// MARK: - Hover list

/// The newest downloads above the Library button while it is hovered (as in Arc): running
/// downloads with their progress, then the newest files with how long ago they came. A
/// click opens the file; a file can be dragged out. The row under the pointer has buttons
/// (Copy, Show in Finder, Move to Trash; Pause or Retry for a download), and a right-click
/// shows the Library page's menu.
struct RecentDownloadsPeek: View {
    static let limit = 4
    let onOpenLibrary: () -> Void
    @ObservedObject var downloads: DownloadManager = .shared
    @Environment(\.themePalette) private var palette

    var body: some View {
        let active = Array(downloads.active.prefix(Self.limit))
        let files = DownloadsLibrary.recent(downloads.files, limit: Self.limit - active.count)
        VStack(alignment: .leading, spacing: 2) {
            ForEach(active) { download in
                PeekRow(icon: { Image(nsImage: NSWorkspace.shared.icon(for: .init(filenameExtension: download.url.pathExtension) ?? .data))
                        .resizable().frame(width: 34, height: 34) },
                        name: download.name, detail: download.progressText,
                        fraction: download.fraction, failed: download.isFailed,
                        buttons: { hovering in
                            if download.isFailed {
                                HoverIconButton(systemName: "arrow.clockwise", help: "Retry") { downloads.retry(download) }
                            } else if hovering {
                                HoverIconButton(systemName: download.isPaused ? "play.fill" : "pause.fill",
                                                help: download.isPaused ? "Resume" : "Pause") {
                                    download.isPaused ? downloads.resume(download) : downloads.pause(download)
                                }
                            }
                            HoverIconButton(systemName: "xmark", help: download.isFailed ? "Remove" : "Cancel") { downloads.cancel(download) }
                        }) { onOpenLibrary() }
            }
            ForEach(files) { file in
                PeekRow(icon: { FileThumbnail(url: file.url, side: 34) },
                        name: file.name, detail: DownloadsLibrary.ago(file.date, now: Date()),
                        buttons: { hovering in if hovering { FileButtons(url: file.url) } }) {
                    downloads.open(file.url)
                }
                .onDrag { NSItemProvider(contentsOf: file.url) ?? NSItemProvider() }
                .contextMenu { FileMenu(url: file.url) }
            }
            if active.isEmpty, files.isEmpty {
                Text("No downloads yet")
                    .font(Theme.ui(13)).foregroundColor(palette.secondaryText.color)
                    .frame(maxWidth: .infinity).padding(.vertical, 16)
            }
        }
        .padding(6)
        .padding(.top, Self.fade)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Covers the tabs behind it, fading in at the top.
        .background(
            ThemeFill(palette: palette, opaque: true)
                .mask(VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: Self.fade)
                    Color.black
                })
        )
    }

    /// The height of the fade above the list.
    private static let fade: CGFloat = 44
}

/// The buttons of the file under the pointer.
private struct FileButtons: View {
    let url: URL
    /// A check mark for a moment: copying shows nothing by itself.
    @State private var copied = false

    var body: some View {
        let manager = DownloadManager.shared
        HStack(spacing: 2) {
            HoverIconButton(systemName: copied ? "checkmark" : "doc.on.doc", help: copied ? "Copied" : "Copy") {
                manager.copy(url)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
            }
            HoverIconButton(systemName: "magnifyingglass", help: "Show in Finder") { manager.showInFinder(url) }
            HoverIconButton(systemName: "trash", help: "Move to Trash") { manager.moveToTrash(url) }
        }
    }
}

private struct PeekRow<Icon: View, Buttons: View>: View {
    @ViewBuilder let icon: () -> Icon
    let name: String
    let detail: String
    var fraction: Double? = nil
    var failed = false
    var showsBar = false
    /// At the end of the row; told whether the pointer is on it.
    @ViewBuilder let buttons: (Bool) -> Buttons
    let action: () -> Void
    @Environment(\.themePalette) private var palette
    @Environment(\.peekShowsButtons) private var peekShowsButtons
    @State private var hovering = false

    init(@ViewBuilder icon: @escaping () -> Icon, name: String, detail: String,
         fraction: Double? = nil, failed: Bool = false, @ViewBuilder buttons: @escaping (Bool) -> Buttons,
         action: @escaping () -> Void) {
        self.icon = icon
        self.name = name
        self.detail = detail
        self.fraction = fraction
        self.failed = failed
        self.buttons = buttons
        self.showsBar = fraction != nil || failed || detail.contains("%")
        self.action = action
    }

    var body: some View {
        HStack(spacing: 10) {
            icon()
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(Theme.ui(14, .medium)).lineLimit(1).truncationMode(.middle)
                    .foregroundColor(palette.primaryText.color)
                if showsBar { ProgressBar(fraction: fraction, failed: failed).padding(.vertical, 2) }
                Text(detail)
                    .font(Theme.ui(12)).monospacedDigit().lineLimit(1)
                    .foregroundColor(failed ? Theme.red : palette.secondaryText.color)
            }
            Spacer(minLength: 0)
            HStack(spacing: 2) { buttons(hovering || peekShowsButtons) }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
            .fill(hovering ? palette.hover.color : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: action)
        .help(name)
    }
}

private struct PeekShowsButtonsKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Smoke tests: the hover list's rows show their buttons without a pointer.
    var peekShowsButtons: Bool {
        get { self[PeekShowsButtonsKey.self] }
        set { self[PeekShowsButtonsKey.self] = newValue }
    }
}
