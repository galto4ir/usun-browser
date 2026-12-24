import AppKit
import Combine
import UsunCore

/// A download that hasn't finished, as the Library shows it.
struct ActiveDownload: Identifiable, Equatable {
    let id: UInt32
    var url: URL
    var sourceURL: String
    var receivedBytes: Int64
    var totalBytes: Int64
    var speed: Int64
    var state: UBDownloadState
    var isIncognito = false

    var name: String { url.lastPathComponent }
    /// 0...1, nil when the total is unknown.
    var fraction: Double? {
        totalBytes > 0 ? min(1, Double(receivedBytes) / Double(totalBytes)) : nil
    }
    var isPaused: Bool { state == .paused }
    var isFailed: Bool { state == .failed }
    var progressText: String {
        if isFailed { return "Failed" }
        return DownloadsLibrary.progressText(received: receivedBytes, total: totalBytes, speed: speed, paused: isPaused)
    }
}

/// The app's downloads: those running (reported by UBDownloads) and the files in the
/// downloads folder (the whole folder, kept up to date by a folder watcher). One for the app.
@MainActor
final class DownloadManager: NSObject, ObservableObject, UBDownloadsDelegate {
    static let shared = DownloadManager()

    /// ~/Downloads, or USUN_DOWNLOADS_DIR (smoke runs).
    let folder: URL
    @Published private(set) var active: [ActiveDownload] = []
    /// Every file and folder in `folder`, newest first.
    @Published private(set) var files: [DownloadsLibrary.File] = []
    /// "ZIP archive from example.com" per file.
    @Published private(set) var subtitles: [URL: String] = [:]
    /// The folder can't be read (macOS privacy settings).
    @Published private(set) var accessDenied = false
    /// A download finished since the Library was last looked at (the button's dot).
    @Published private(set) var hasUnseenFinished = false
    /// Opens a URL in a new tab of the window in front: a retry whose tab has closed.
    /// (address, whether it belongs in an incognito window)
    var openInNewTab: ((String, Bool) -> Void)?
    /// Called after each download finishes (smoke runs).
    var onFinished: ((URL) -> Void)?

    private var watcher: DispatchSourceFileSystemObject?
    private var reloadPending = false
    private let loadQueue = DispatchQueue(label: "usun.downloads.load", qos: .utility)

    private override init() {
        if let override = ProcessInfo.processInfo.environment["USUN_DOWNLOADS_DIR"], !override.isEmpty {
            folder = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")
        }
        super.init()
    }

    /// Takes the engine's downloads. Call once at launch. The folder is read only from the
    /// first time the Library opens or a download finishes (macOS asks for access to
    /// Downloads then, not at every launch).
    func start() {
        UBDownloads.shared.delegate = self
    }

    /// Starts watching and reading the folder, once.
    func ensureWatching() {
        guard watcher == nil else { return }
        watchFolder()
        reload()
    }

    /// Overall progress of running downloads (0...1), nil when nothing runs or no total is known.
    var overallFraction: Double? {
        let running = active.filter { !$0.isFailed && $0.totalBytes > 0 }
        guard !running.isEmpty else { return nil }
        let total = running.reduce(Int64(0)) { $0 + $1.totalBytes }
        let received = running.reduce(Int64(0)) { $0 + $1.receivedBytes }
        return min(1, Double(received) / Double(total))
    }

    var isDownloading: Bool { active.contains { !$0.isFailed } }

    func markSeen() { hasUnseenFinished = false }

    /// For development pictures (USUN_SNAPSHOT_REVEAL=library): a running download that isn't real.
    func addPreviewDownload() {
        active.insert(ActiveDownload(id: .max, url: folder.appendingPathComponent("photos-1-001 (3).zip"),
                                     sourceURL: "https://example.com/photos.zip", receivedBytes: 18_300_000,
                                     totalBytes: 43_600_000, speed: 2_100_000, state: .inProgress), at: 0)
    }

    // MARK: UBDownloadsDelegate

    nonisolated func pathForDownload(withSuggestedName suggestedName: String) -> String? {
        MainActor.assumeIsolated {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let reserved = Set(active.map(\.url.path))
            return DownloadsLibrary.uniqueURL(in: folder, suggestedName: suggestedName) { url in
                reserved.contains(url.path) || FileManager.default.fileExists(atPath: url.path)
            }.path
        }
    }

    nonisolated func downloadDidUpdate(_ item: UBDownloadItem) {
        let id = item.identifier
        let url = URL(fileURLWithPath: item.path)
        let source = item.url
        let referrer = item.originalURL
        let received = item.receivedBytes, total = item.totalBytes, speed = item.speed
        let state = item.state
        let isIncognito = item.isIncognito
        MainActor.assumeIsolated {
            update(id: id, url: url, source: source, original: referrer, received: received, total: total,
                   speed: speed, state: state, isIncognito: isIncognito)
        }
    }

    private func update(id: UInt32, url: URL, source: String, original: String, received: Int64, total: Int64,
                        speed: Int64, state: UBDownloadState, isIncognito: Bool) {
        let index = active.firstIndex { $0.id == id }
        switch state {
        case .complete:
            if let index { active.remove(at: index) }
            if isIncognito {
                removexattr(url.path, Self.whereFromsKey, 0)  // Chromium may have written it
            } else {
                Self.recordSource(url: url, sources: [source, original])
            }
            hasUnseenFinished = true
            ensureWatching()
            scheduleReload()
            onFinished?(url)
        case .cancelled:
            if let index { active.remove(at: index) }
        default:
            let download = ActiveDownload(id: id, url: url, sourceURL: source, receivedBytes: received,
                                          totalBytes: total, speed: speed, state: state, isIncognito: isIncognito)
            if let index { active[index] = download } else { active.insert(download, at: 0) }
        }
    }

    /// Saves a file Usun made itself (a screenshot) in the folder, as "name (1)" if the name
    /// is taken; its "Where from" is `source`. Throws when the folder can't be written.
    func save(_ data: Data, suggestedName: String, source: String) async throws -> URL {
        let folder = self.folder
        let reserved = Set(active.map(\.url.path))
        let url = try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = DownloadsLibrary.uniqueURL(in: folder, suggestedName: suggestedName) { url in
                reserved.contains(url.path) || FileManager.default.fileExists(atPath: url.path)
            }
            try data.write(to: url, options: .withoutOverwriting)
            return url
        }.value
        Self.recordSource(url: url, sources: [source])
        ensureWatching()
        scheduleReload()
        return url
    }

    // MARK: Actions

    func pause(_ download: ActiveDownload) { UBDownloads.shared.pause(download.id) }
    func resume(_ download: ActiveDownload) { UBDownloads.shared.resume(download.id) }

    /// Cancels a running download, removes a failed one: gone from the list at once, without
    /// waiting for Chromium to say so.
    func cancel(_ download: ActiveDownload) {
        active.removeAll { $0.id == download.id }
        UBDownloads.shared.cancel(download.id)
    }

    func retry(_ download: ActiveDownload) {
        active.removeAll { $0.id == download.id }
        if !UBDownloads.shared.retry(download.id, url: download.sourceURL) {
            openInNewTab?(download.sourceURL, download.isIncognito)
        }
    }

    /// The incognito session ended: its unfinished downloads leave the list, with their addresses.
    func forgetIncognito() {
        for download in active where download.isIncognito { cancel(download) }
    }

    func open(_ url: URL) { NSWorkspace.shared.open(url) }

    // Smoke tests replace these, to leave the user's clipboard, Finder and Trash alone.
    var pasteboard = NSPasteboard.general
    var reveal: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    var recycle: (URL, @escaping () -> Void) -> Void = { url, done in
        NSWorkspace.shared.recycle([url]) { _, _ in done() }
    }

    func showInFinder(_ url: URL) { reveal(url) }

    func copy(_ url: URL) {
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
    }

    func moveToTrash(_ url: URL) {
        recycle(url) { [weak self] in
            Task { @MainActor in self?.scheduleReload() }
        }
    }

    // MARK: Folder

    private func watchFolder() {
        let descriptor = Darwin.open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleReload() }
        }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.resume()
        watcher = source
    }

    /// Reloads once things have settled (a download writes the folder many times).
    private func scheduleReload() {
        guard !reloadPending else { return }
        reloadPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            self.reloadPending = false
            self.reload()
        }
    }

    func reload() {
        let folder = self.folder
        loadQueue.async {
            let result = Self.load(folder)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    switch result {
                    case .success(let (files, subtitles)):
                        self.accessDenied = false
                        self.files = files
                        self.subtitles = subtitles
                    case .failure:
                        self.accessDenied = true
                        self.files = []
                    }
                }
            }
        }
    }

    private nonisolated static func load(_ folder: URL) -> Result<([DownloadsLibrary.File], [URL: String]), Error> {
        let keys: [URLResourceKey] = [.isDirectoryKey, .addedToDirectoryDateKey, .creationDateKey,
                                      .localizedTypeDescriptionKey, .isPackageKey]
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        } catch {
            // A missing folder is just empty; anything else (permission) is reported.
            if (error as NSError).code == NSFileReadNoSuchFileError { return .success(([], [:])) }
            return .failure(error)
        }
        var files: [DownloadsLibrary.File] = []
        var subtitles: [URL: String] = [:]
        for url in urls where url.pathExtension != "crdownload" {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isFolder = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
            let date = values?.addedToDirectoryDate ?? values?.creationDate ?? .distantPast
            let source = whereFrom(url)
            files.append(.init(url: url, date: date, isFolder: isFolder, source: source))
            subtitles[url] = DownloadsLibrary.subtitle(kind: values?.localizedTypeDescription ?? "File", source: source)
        }
        return .success((DownloadsLibrary.filter(files, kind: .all, query: ""), subtitles))
    }

    // MARK: Where from

    private nonisolated static let whereFromsKey = "com.apple.metadata:kMDItemWhereFroms"

    /// The first web address in the file's "Where from" (as Finder shows it), if any.
    private nonisolated static func whereFrom(_ url: URL) -> URL? {
        let size = getxattr(url.path, whereFromsKey, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(url.path, whereFromsKey, $0.baseAddress, size, 0, 0) }
        guard read == size,
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String]
        else { return nil }
        return list.lazy.compactMap { URL(string: $0) }.first { $0.scheme == "http" || $0.scheme == "https" }
    }

    /// Writes the download's addresses into the file's "Where from", as Safari and Chrome do.
    private static func recordSource(url: URL, sources: [String]) {
        let list = sources.filter { !$0.isEmpty && !$0.hasPrefix("data:") && !$0.hasPrefix("blob:") }
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        guard !list.isEmpty,
              let data = try? PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0)
        else { return }
        _ = data.withUnsafeBytes { setxattr(url.path, whereFromsKey, $0.baseAddress, data.count, 0, 0) }
    }
}
