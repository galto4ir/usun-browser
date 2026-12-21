import QuickLookThumbnailing
import SwiftUI
import UsunCore

/// Whether a window's Library is open, and which part it shows.
@MainActor
final class LibraryModel: ObservableObject {
    enum Part: String, CaseIterable { case media = "Media", downloads = "Downloads" }

    @Published private(set) var isOpen = false
    @Published var part: Part = .downloads
    @Published var query = ""
    @Published var kind: DownloadsLibrary.Kind = .all

    func open(_ part: Part? = nil) {
        if let part { self.part = part }
        isOpen = true
        DownloadManager.shared.ensureWatching()
        DownloadManager.shared.markSeen()
    }

    func close() { isOpen = false }

    func toggle() { isOpen ? close() : open() }
}

/// The Library over the whole sidebar (as in Arc): Media (a grid of the downloaded
/// images and videos) and Downloads (running downloads, then the downloads folder by day).
struct LibraryPanel: View {
    @ObservedObject var model: LibraryModel
    @ObservedObject var downloads: DownloadManager = .shared
    @Environment(\.themePalette) private var palette

    var body: some View {
        VStack(spacing: 8) {
            header
            if model.part == .downloads { searchRow }
            if downloads.accessDenied {
                accessMessage
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 2, pinnedViews: []) {
                        if model.part == .downloads {
                            downloadsContent
                        } else {
                            mediaContent
                        }
                    }
                    .padding(.bottom, 10)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .onExitCommand { model.close() }
        .onChange(of: downloads.hasUnseenFinished) { _, unseen in
            if unseen { downloads.markSeen() }  // seen as it happens
        }
    }

    // MARK: Header

    /// The back arrow, "Library" and the folder button; under them the Media | Downloads
    /// switch, its halves as wide as the sidebar allows.
    private var header: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                HoverIconButton(systemName: "chevron.left", help: "Back to tabs (Esc)") { model.close() }
                Text("Library")
                    .font(Theme.ui(14, .semibold))
                    .foregroundColor(palette.primaryText.color)
                Spacer(minLength: 0)
                HoverIconButton(systemName: "folder", help: "Open the Downloads folder") {
                    DownloadManager.shared.open(downloads.folder)
                }
            }
            HStack(spacing: 2) {
                ForEach(LibraryModel.Part.allCases, id: \.self) { part in
                    partButton(part)
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.hover.color))
        }
    }

    private func partButton(_ part: LibraryModel.Part) -> some View {
        let selected = model.part == part
        let label = Text(part.rawValue).font(Theme.ui(12, .semibold)).lineLimit(1)
        return Button { withAnimation(Theme.crossFade) { model.part = part } } label: {
            // With its icon while there is room for both.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    Image(systemName: part == .media ? "photo.on.rectangle" : "arrow.down.circle")
                        .font(.system(size: 11, weight: .medium))
                    label
                }
                label
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .frame(height: 24)
            .foregroundColor(selected ? palette.primaryText.color : palette.secondaryText.color)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(selected ? palette.selection.color : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var searchRow: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium))
                    .foregroundColor(palette.tertiaryText.color)
                TextField("Search Downloads…", text: $model.query)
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
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.hover.color))
            Menu {
                Picker("Show", selection: $model.kind) {
                    ForEach(DownloadsLibrary.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: model.kind == .all
                      ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    .font(.system(size: 14, weight: .medium))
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
        let media = downloads.files.filter { !$0.isFolder && DownloadsLibrary.isMedia($0.name) }
        if media.isEmpty {
            emptyMessage("Images and videos you download show here")
        }
        ForEach(DownloadsLibrary.sections(media, now: Date())) { section in
            sectionTitle(section.title)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72, maximum: 140), spacing: 6)], spacing: 6) {
                ForEach(section.files) { file in
                    MediaTile(file: file)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(Theme.ui(12, .semibold))
            .foregroundColor(palette.tertiaryText.color)
            .padding(.horizontal, 8)
            .padding(.top, 10)
            .padding(.bottom, 2)
    }

    private func emptyMessage(_ text: String) -> some View {
        Text(text)
            .font(Theme.ui(12))
            .foregroundColor(palette.tertiaryText.color)
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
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
        .frame(height: 3)
        .clipShape(Capsule())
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
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(hovering ? 0.5 : 0.08), lineWidth: hovering ? 2 : 1))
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
        .onHover { hovering = $0 }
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
