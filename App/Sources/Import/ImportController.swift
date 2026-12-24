import AppKit
import Security
import UsunCore

/// One thing the user can import (a row of the import sheet): an Arc Space, or a browser
/// profile of Chrome, Brave or Edge. Each becomes one new Usun Profile.
struct ImportChoice: Identifiable {
    /// "arc:<spaceID>" or "chrome:Profile 1".
    let id: String
    let source: ImportSource
    /// "Work" or "Chrome – Person 1": also the new Profile's name.
    let title: String
    /// "Arc Space · 12 tabs" or "Browser profile".
    let subtitle: String
    /// The browser profile folder (inside the browser's data folder) holding its
    /// bookmarks, history and cookies.
    let profileDirectory: String
    /// The Space, for its emoji, colour, theme, folders and tabs. nil for a browser profile.
    let arcSpace: ArcSidebar.Space?
    /// The Space's icon as `ProfileIcon.stored` has it: its emoji, or its Arc icon as an SF
    /// Symbol this Mac has ("symbol:globe.americas.fill"); nil for the next palette icon.
    var arcIcon: String?
    /// The favorites of the Arc profile folder the Space uses (Arc keeps them per folder).
    /// The first chosen Space of that folder gets them, pinned and first.
    var arcFavorites: [ImportedTab] = []
}

/// What to bring over. Tabs only exist for Arc Spaces.
struct ImportOptions {
    var tabs = true
    var bookmarks = true
    var history = true
    var cookies = true
    var passwords = true
}

/// One step of a running import, for one item.
struct ImportProgressEvent {
    let choiceID: String
    let stage: ImportStage
    /// The item's summary entry, sent with its final `.done` or `.failed` event (nil when
    /// it was never saved).
    var result: ImportSummary.Profile? = nil
}

extension ImportChoice {
    /// The UI-free part, for UsunCore's ImportFlow.
    var summary: ImportChoiceSummary {
        ImportChoiceSummary(id: id, source: source, title: title, detail: subtitle, icon: arcIcon, isSpace: arcSpace != nil)
    }
}

/// Imports from other browsers: finds what is there, reads it (always from copies), writes
/// new Profiles into the store and their cookies into the engine. No UI here. Use it from
/// the main thread.
///
/// The Safe Storage passwords, the keys made from them and the cookie values stay in
/// memory: none of them is ever logged or written anywhere but into the new Profile.
///
/// A smoke run reads only USUN_SMOKE_IMPORT_ROOT, takes the password from
/// USUN_SMOKE_IMPORT_PASSWORD, and never touches the Keychain or looks at running apps.
final class ImportController {
    /// How many cookies are handed to the engine at once; the next batch waits for these.
    static let cookieBatchSize = 50
    /// How long the engine has to answer a batch of cookies, or the flush, before the
    /// import gives up on the missing answers and goes on.
    static let engineTimeout: TimeInterval = 15
    /// The problem line for those missing answers.
    static let engineSilentProblem = "Some cookies could not be written (the browser engine did not answer)."

    private let profiles: ProfileManager
    private let applicationSupport: URL
    /// Set by Stop; read between profiles (on the reading queue too) and between batches.
    private let stopFlag = Flag()

    init(profiles: ProfileManager, applicationSupport: URL = ImportController.defaultApplicationSupport) {
        self.profiles = profiles
        self.applicationSupport = applicationSupport
    }

    /// ~/Library/Application Support. In a smoke run: the fixture folder, or a folder that
    /// doesn't exist, so a test can never read the user's own browsers.
    static var defaultApplicationSupport: URL {
        if SmokeRunner.isConfigured {
            let root = ProcessInfo.processInfo.environment["USUN_SMOKE_IMPORT_ROOT"] ?? ""
            return URL(fileURLWithPath: root.isEmpty ? "/var/empty/usun-no-import" : root, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    // MARK: What can be imported

    /// What can be imported: Arc's Spaces, then each Chrome, Brave and Edge profile.
    /// If Arc's Spaces can't be read, Arc's browser profiles are offered like the others'.
    func choices() -> [ImportChoice] {
        ImportSource.available(in: applicationSupport).flatMap { source -> [ImportChoice] in
            if let sidebar = arcSidebar(of: source), !sidebar.spaces.isEmpty {
                return sidebar.spaces.map { space in
                    let title = space.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    return ImportChoice(
                        id: "\(source.rawValue):\(space.id)", source: source,
                        title: title.isEmpty ? "Untitled Space" : title,
                        subtitle: "Arc Space · \(Self.counted(space.tabs.count, "tab"))",
                        profileDirectory: space.profileDirectory, arcSpace: space,
                        arcIcon: Self.icon(of: space),
                        arcFavorites: sidebar.favorites[space.profileDirectory] ?? []
                    )
                }
            }
            let localState = source.dataFolder(in: applicationSupport).appendingPathComponent("Local State")
            let browserProfiles = ChromiumData.profiles(localState: (try? Self.readCopy(of: localState)) ?? Data())
            return browserProfiles.map { profile in
                ImportChoice(
                    id: "\(source.rawValue):\(profile.directory)", source: source,
                    title: "\(source.displayName) – \(profile.name)", subtitle: "Browser profile",
                    profileDirectory: profile.directory, arcSpace: nil
                )
            }
        }
    }

    /// The Space's emoji, else its named icon as a symbol (`ProfileIcon.fromArc`, checked
    /// against the symbols this Mac has), else nil.
    static func icon(of space: ArcSidebar.Space) -> String? {
        if let emoji = space.icon { return emoji }
        guard let name = space.iconName else { return nil }
        return ProfileIcon.fromArc(name, exists: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil })?
            .stored
    }

    private func arcSidebar(of source: ImportSource) -> ArcSidebar.Result? {
        guard let file = source.arcSidebarFile(in: applicationSupport),
              FileManager.default.fileExists(atPath: file.path) else { return nil }
        do {
            return try ArcSidebar.read(from: Self.readCopy(of: file))
        } catch {
            NSLog("Usun: could not read Arc's Spaces: %@", Self.describe(error))
            return nil
        }
    }

    /// Names of chosen browsers that are running (they must be quit first). Always empty
    /// in a smoke run.
    func runningBrowsers(for choices: [ImportChoice]) -> [String] {
        Self.sources(of: choices).filter(Self.isRunning).map(\.displayName)
    }

    /// A Profile the import created (for its icon), or nil if it is gone.
    func profile(_ id: String) -> ProfileRecord? { profiles.profile(id) }

    /// Whether the browser is running. Always false in a smoke run. Any thread.
    private static func isRunning(_ source: ImportSource) -> Bool {
        guard !SmokeRunner.isConfigured else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleIdentifier).isEmpty
    }

    // MARK: Importing

    /// Stop: the import ends after the current step. What was imported stays; the
    /// summary says the rest was not imported.
    func stop() {
        stopFlag.set()
    }

    /// Stopped by the user, or the app is quitting: no next step starts (and no new
    /// engine context is made).
    private var isStopped: Bool { stopFlag.isSet || UBEngine.isQuitting }

    /// The import that is running, if any (main thread).
    private(set) static var current: ImportController?

    /// The app is quitting (AppDelegate.tearDown): the import stops after its current
    /// step and neither its progress nor its completion is called any more.
    func cancel() {
        isCancelled = true
        stopFlag.set()
        if Self.current === self { Self.current = nil }
    }

    private var isCancelled = false

    /// Imports the chosen items. `progress` gets one event per step and item
    /// (main thread). Every item that was read ends with a `.done` or `.failed` event
    /// before completion; items never read (stopped early) get none. Completion on the main thread with the summary
    /// (cookie counts filled in), one entry per imported choice, in order; never called
    /// after `cancel()`.
    func run(
        _ choices: [ImportChoice], options: ImportOptions,
        progress: @escaping (ImportProgressEvent) -> Void, completion: @escaping (ImportSummary) -> Void
    ) {
        Self.current = self
        let progress: (ImportProgressEvent) -> Void = { [weak self] event in
            guard let self, !self.isCancelled else { return }
            progress(event)
        }
        let completion: (ImportSummary) -> Void = { [weak self] summary in
            guard let self else { return }
            if Self.current === self { Self.current = nil }
            guard !self.isCancelled else { return }
            completion(summary)
        }
        let root = applicationSupport
        // Copies left by an import that was killed (only one import runs at a time).
        ImportFiles.removeStaleCopies()
        DispatchQueue.global(qos: .userInitiated).async {
            // 1. The keys (cookies and passwords share it): one Keychain question per browser, asked here so the
            // window keeps drawing while macOS shows its prompt.
            var keys: [ImportSource: CookieKey] = [:]
            if options.cookies || options.passwords {
                for source in Self.sources(of: choices) {
                    keys[source] = Self.cookieKey(for: source)
                }
            }
            // 2. Read everything, from copies.
            let stopFlag = self.stopFlag
            let readings = Self.read(
                choices, options: options, keys: keys, root: root, isStopped: { stopFlag.isSet }
            ) { event in
                DispatchQueue.main.async { progress(event) }
            }
            DispatchQueue.main.async {
                // 3. New profiles with their tabs, bookmarks and history, one per turn.
                self.save(readings, from: 0, summary: ImportSummary(), progress: progress) { summary in
                    self.profiles.reload()
                    // 4. Cookies, one profile after the other; then 5. the summary.
                    self.writeCookies(
                        from: 0, ids: readings.map(\.choiceID), cookies: readings.map(\.profile.cookies),
                        summary: summary, progress: progress, completion: completion
                    )
                }
            }
        }
    }

    /// Saves `readings[index...]` as new Profiles, one per main-queue turn: the
    /// `.saving` event draws before each, and the window stays responsive between
    /// them. Ends early once stopped.
    private func save(
        _ readings: [Reading], from index: Int, summary: ImportSummary,
        progress: @escaping (ImportProgressEvent) -> Void, completion: @escaping (ImportSummary) -> Void
    ) {
        var summary = summary
        guard index < readings.count else { return completion(summary) }
        if isStopped {
            summary.stopped = true
            return completion(summary)
        }
        let reading = readings[index]
        if !reading.skipped { progress(ImportProgressEvent(choiceID: reading.choiceID, stage: .saving)) }
        DispatchQueue.main.async {
            if self.isStopped {
                summary.stopped = true
                return completion(summary)
            }
            var entry = reading.skipped
                ? ImportSummary.Profile(profileID: "", name: reading.profile.name)
                : Importer(store: self.profiles.store).run(reading.profile)
            if !entry.profileID.isEmpty {
                if let favicons = self.profiles.favicons {
                    Self.saveIcons(reading.icons, profileID: entry.profileID, in: favicons)
                }
            }
            entry.cookiesFound += reading.undecrypted
            if !entry.profileID.isEmpty, !reading.logins.isEmpty {
                do {
                    entry.passwordsImported = try self.profiles.store.passwords.add(reading.logins, profileID: entry.profileID)
                } catch {
                    entry.problems.append("Passwords were not imported: \(Self.describe(error))")
                }
            }
            entry.problems += reading.problems
            summary.profiles.append(entry)
            self.save(readings, from: index + 1, summary: summary, progress: progress, completion: completion)
        }
    }

    /// What was read for one choice, and what went wrong while reading it.
    private struct Reading {
        /// The ImportChoice it was read for.
        var choiceID: String
        var profile: ImportedProfile
        var problems: [String] = []
        /// Cookies that were found but could not be decrypted.
        var undecrypted = 0
        /// Its saved logins, decrypted: for `PasswordStore` only.
        var logins: [ImportedLogin] = []
        /// Nothing was read (the browser was opened during the import): no Profile is
        /// created, the summary only gives `problems`.
        var skipped = false
        /// Arc's cached site icons for the tabs: a page's URL and its PNG, one per host.
        var icons: [(url: String, png: Data)] = []
    }

    /// One browser profile folder's data. Two Arc Spaces can share a folder: it is read once.
    private struct FolderData {
        var bookmarks: [ImportedBookmark] = []
        var history: [ImportedVisit] = []
        var cookies: [ImportedCookie] = []
        var undecrypted = 0
        var savedPasswords = 0
        var logins: [ImportedLogin] = []
        var problems: [String] = []
    }

    /// Builds one ImportedProfile per choice (background queue), until `isStopped`. A
    /// reader that fails becomes a problem line for that profile; the rest is still read.
    /// Before a browser's first item is read it must still not be running (the user may
    /// have opened it after clicking Import): if it is, none of its items is read.
    private static func read(
        _ choices: [ImportChoice], options: ImportOptions, keys: [ImportSource: CookieKey], root: URL,
        isStopped: () -> Bool, progress: (ImportProgressEvent) -> Void
    ) -> [Reading] {
        var folders: [String: FolderData] = [:]
        var readings: [Reading] = []
        var opened: [ImportSource: Bool] = [:]
        // Folders whose favorites a Space has been given.
        var favoritesGiven: Set<String> = []
        for choice in choices {
            if isStopped() { break }
            if opened[choice.source] == nil { opened[choice.source] = isRunning(choice.source) }
            if opened[choice.source] == true {
                readings.append(Reading(
                    choiceID: choice.id, profile: ImportedProfile(name: choice.title),
                    problems: ["\(choice.source.displayName) was opened during the import; quit it and import again."],
                    skipped: true
                ))
                continue
            }
            let cacheKey = "\(choice.source.rawValue)/\(choice.profileDirectory)"
            var data: FolderData
            if let cached = folders[cacheKey] {
                data = cached
                // The same browser profile again: its saved passwords were counted already.
                data.savedPasswords = 0
            } else {
                let folder = choice.source.dataFolder(in: root)
                    .appendingPathComponent(choice.profileDirectory, isDirectory: true)
                data = read(folder, of: choice, options: options, key: keys[choice.source], progress: progress)
                folders[cacheKey] = data
            }
            var profile = ImportedProfile(
                name: choice.title, icon: choice.arcIcon, color: choice.arcSpace?.color, theme: choice.arcSpace?.theme,
                bookmarks: data.bookmarks, history: data.history, cookies: data.cookies,
                savedPasswordCount: data.savedPasswords
            )
            var icons: [(url: String, png: Data)] = []
            if options.tabs, let space = choice.arcSpace {
                // The folder's favorites go to its first chosen Space.
                if favoritesGiven.insert(cacheKey).inserted { profile.favorites = choice.arcFavorites }
                profile.pinned = space.pinned
                profile.today = space.today
                if let folder = choice.source.arcIconCacheFolder(in: root) {
                    icons = arcIcons(for: profile.allTabs, in: folder)
                }
            }
            readings.append(Reading(
                choiceID: choice.id, profile: profile, problems: data.problems, undecrypted: data.undecrypted, logins: data.logins,
                icons: icons
            ))
        }
        return readings
    }

    /// Arc's cached icon of each tab (`SidebarItemsFaviconCache/<md5(item id)>`), read from
    /// a copy, for the first tab of each http or https host that has one. Files that are
    /// missing, larger than `FaviconCache.maximumSize` or not PNGs are skipped.
    private static func arcIcons(for tabs: [ImportedTab], in folder: URL) -> [(url: String, png: Data)] {
        var icons: [(url: String, png: Data)] = []
        var hosts: Set<String> = []
        for tab in tabs {
            guard let id = tab.arcID, let components = URLComponents(string: tab.url),
                  let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let host = components.host?.lowercased(), !host.isEmpty, !hosts.contains(host) else { continue }
            let file = folder.appendingPathComponent(ArcSidebar.iconCacheName(forItemID: id))
            // Checked before copying, so a huge file is never copied.
            guard let size = (try? FileManager.default.attributesOfItem(atPath: file.resolvingSymlinksInPath().path))?[.size]
                    as? NSNumber, size.intValue <= FaviconCache.maximumSize,
                  let png = try? readCopy(of: file), FaviconCache.isAcceptable(png) else { continue }
            hosts.insert(host)
            icons.append((tab.url, png))
        }
        return icons
    }

    /// Saves the icons read by `arcIcons` as the new profile's (main thread). A failure is
    /// only logged: the tabs show the generic icon until their pages load.
    private static func saveIcons(_ icons: [(url: String, png: Data)], profileID: String, in cache: FaviconCache) {
        for icon in icons {
            do {
                try cache.store(icon.png, forURL: icon.url, profileID: profileID)
            } catch {
                NSLog("Usun: could not save an imported site icon: %@", describe(error))
            }
        }
    }

    private static func read(
        _ folder: URL, of choice: ImportChoice, options: ImportOptions, key: CookieKey?, progress: (ImportProgressEvent) -> Void
    ) -> FolderData {
        var data = FolderData()
        let now = Date()
        if options.bookmarks {
            progress(ImportProgressEvent(choiceID: choice.id, stage: .readingBookmarks))
            // A profile without bookmarks has no Bookmarks file: that is not a problem.
            let file = folder.appendingPathComponent("Bookmarks")
            if FileManager.default.fileExists(atPath: file.path) {
                do {
                    data.bookmarks = ChromiumData.bookmarks(from: try readCopy(of: file))
                } catch {
                    data.problems.append("Bookmarks could not be read: \(describe(error))")
                }
            }
        }
        if options.history {
            progress(ImportProgressEvent(choiceID: choice.id, stage: .readingHistory))
            do {
                data.history = try ChromiumData.history(profileFolder: folder, now: now)
            } catch {
                data.problems.append("History could not be read: \(describe(error))")
            }
        }
        if options.cookies {
            switch key {
            case .key(let key)?:
                progress(ImportProgressEvent(choiceID: choice.id, stage: .readingCookies))
                do {
                    let read = try ChromiumData.cookies(profileFolder: folder, key: key, now: now)
                    data.cookies = read.cookies
                    data.undecrypted = read.failed
                    if read.failed > 0 {
                        data.problems.append(
                            "\(counted(read.failed, "cookie")) could not be decrypted and \(read.failed == 1 ? "was" : "were") left out."
                        )
                    }
                } catch {
                    data.problems.append("Cookies could not be read: \(describe(error))")
                }
            case .notFound?:
                data.problems.append(
                    "Cookies were not imported: no “\(choice.source.keychainService)” key was found in the Keychain."
                )
            case .failed(let status)?:
                data.problems.append("Cookies were not imported: the Keychain could not be read (error \(status)).")
            case .denied?, nil:
                data.problems.append(
                    "Cookies were not imported: Keychain access to “\(choice.source.keychainService)” was not allowed."
                )
            }
        }
        data.savedPasswords = ChromiumData.savedPasswordCount(profileFolder: folder)
        if options.passwords, data.savedPasswords > 0 {
            progress(ImportProgressEvent(choiceID: choice.id, stage: .readingPasswords))
            let read = readLogins(folder, key: key, source: choice.source)
            data.logins = read.logins
            data.problems += read.problems
        }
        return data
    }

    /// A profile folder's saved logins, decrypted, or why there are none.
    private static func readLogins(
        _ folder: URL, key: CookieKey?, source: ImportSource
    ) -> (logins: [ImportedLogin], problems: [String]) {
        switch key {
        case .key(let key)?:
            do {
                let read = try ChromiumData.logins(profileFolder: folder, key: key)
                guard read.failed > 0 else { return (read.logins, []) }
                return (read.logins, [
                    "\(counted(read.failed, "password")) could not be decrypted and \(read.failed == 1 ? "was" : "were") left out."
                ])
            } catch {
                return ([], ["Passwords could not be read: \(describe(error))"])
            }
        case .notFound?:
            return ([], ["Passwords were not imported: no “\(source.keychainService)” key was found in the Keychain."])
        case .failed(let status)?:
            return ([], ["Passwords were not imported: the Keychain could not be read (error \(status))."])
        case .denied?, nil:
            return ([], ["Passwords were not imported: Keychain access to “\(source.keychainService)” was not allowed."])
        }
    }

    // MARK: Passwords only, into an existing Profile (Settings › Passwords)

    /// A browser profile whose saved passwords can be added to a Usun Profile.
    struct PasswordSource: Identifiable {
        let source: ImportSource
        let folder: URL
        /// "Arc – Work".
        let title: String
        let count: Int
        var id: String { folder.path }
    }

    /// Every browser profile with saved passwords. Reads copies of files: not on the main thread.
    static func passwordSources(applicationSupport: URL = defaultApplicationSupport) -> [PasswordSource] {
        ImportSource.available(in: applicationSupport).flatMap { source -> [PasswordSource] in
            let data = source.dataFolder(in: applicationSupport)
            let state = (try? readCopy(of: data.appendingPathComponent("Local State"))) ?? Data()
            return ChromiumData.profiles(localState: state).compactMap { profile in
                let folder = data.appendingPathComponent(profile.directory, isDirectory: true)
                let count = ChromiumData.savedPasswordCount(profileFolder: folder)
                guard count > 0 else { return nil }
                return PasswordSource(source: source, folder: folder, title: "\(source.displayName) – \(profile.name)", count: count)
            }
        }
    }

    /// Adds `from`'s passwords to the Profile `profileID`; logins it already has stay as
    /// they are. macOS asks for the browser's key. `completion` on the main thread, with a
    /// sentence for the user.
    static func importPasswords(
        _ from: PasswordSource, into profileID: String, passwords: PasswordStore,
        completion: @escaping (_ message: String, _ ok: Bool) -> Void
    ) {
        guard !isRunning(from.source) else {
            return completion("Quit \(from.source.displayName), then try again.", false)
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let read = readLogins(from.folder, key: cookieKey(for: from.source), source: from.source)
            DispatchQueue.main.async {
                guard !read.logins.isEmpty else {
                    return completion(read.problems.first ?? "No passwords were found.", false)
                }
                do {
                    let added = try passwords.add(read.logins, profileID: profileID)
                    let kept = read.logins.count - added
                    let parts = ["\(counted(added, "password")) added from \(from.title)."]
                        + (kept > 0 ? ["\(kept) already saved and left as \(kept == 1 ? "it was" : "they were")."] : [])
                        + read.problems
                    completion(parts.joined(separator: " "), true)
                } catch {
                    completion("Passwords were not imported: \(describe(error))", false)
                }
            }
        }
    }

    // MARK: Cookies into the engine

    /// Sets the cookies of the profile at `index` in its new Profile, flushes them to
    /// disk, then goes on to the next profile; `completion` after the last one, or once
    /// stopped (the summary then says so). Sends each item's `.writingCookies` and its final
    /// `.done` or `.failed` event.
    private func writeCookies(
        from index: Int, ids: [String], cookies: [[ImportedCookie]], summary: ImportSummary,
        progress: @escaping (ImportProgressEvent) -> Void, completion: @escaping (ImportSummary) -> Void
    ) {
        guard index < summary.profiles.count else { return completion(summary) }
        if isStopped {
            var summary = summary
            summary.stopped = true
            for j in index..<summary.profiles.count {
                let entry = summary.profiles[j]
                progress(ImportProgressEvent(choiceID: ids[j], stage: entry.profileID.isEmpty ? .failed : .done, result: entry))
            }
            for j in summary.profiles.count..<ids.count {
                progress(ImportProgressEvent(choiceID: ids[j], stage: .failed))
            }
            return completion(summary)
        }
        let entry = summary.profiles[index]
        let list = cookies[index]
        let next: (ImportSummary) -> Void = { summary in
            // This item is finished: done, or failed when no Profile was created.
            let entry = summary.profiles[index]
            let failed = entry.profileID.isEmpty || self.profiles.profile(entry.profileID) == nil
            progress(ImportProgressEvent(choiceID: ids[index], stage: failed ? .failed : .done, result: entry))
            self.writeCookies(from: index + 1, ids: ids, cookies: cookies, summary: summary,
                              progress: progress, completion: completion)
        }
        // No profile (it could not be created, or the user has deleted it meanwhile):
        // nowhere to put its cookies.
        guard !entry.profileID.isEmpty, !list.isEmpty, profiles.profile(entry.profileID) != nil else {
            return next(summary)
        }
        guard let context = profiles.context(for: entry.profileID) else {
            var summary = summary
            summary.profiles[index].problems.append(
                "Cookies were not imported: the new profile's storage could not be opened."
            )
            return next(summary)
        }
        progress(ImportProgressEvent(choiceID: ids[index], stage: .writingCookies))
        setCookies(list, from: 0, result: CookieResult(), in: context) { result in
            // Quitting: the engine is going away, so no flush (Chromium writes on its own exit).
            Self.withTimeout({ done in
                if UBEngine.isQuitting { done() } else { context.flushCookies(completion: done) }
            }) { flushTimedOut in
                var summary = summary
                summary.profiles[index].cookiesImported = result.imported
                // Cookies not handed over because the import was stopped are not "refused".
                let refused = result.attempted - result.imported - result.unanswered
                if refused > 0 {
                    summary.profiles[index].problems.append(
                        "\(Self.counted(refused, "cookie")) \(refused == 1 ? "was" : "were") not accepted and left out."
                    )
                }
                if result.unanswered > 0 || flushTimedOut {
                    summary.profiles[index].problems.append(Self.engineSilentProblem)
                }
                // Stopped before all of them were handed over.
                if result.attempted < list.count { summary.stopped = true }
                next(summary)
            }
        }
    }

    /// How a profile's cookies went: how many were handed to the engine, accepted, and
    /// not answered in time (counted as failed).
    private struct CookieResult {
        var attempted = 0
        var imported = 0
        var unanswered = 0
    }

    /// Sets `cookies[start...]` a batch at a time: the next batch starts when every cookie
    /// of this one has been answered, or after `engineTimeout` (the missing answers then
    /// count as failed). Ends early once stopped.
    private func setCookies(
        _ cookies: [ImportedCookie], from start: Int, result: CookieResult, in context: UBProfileContext,
        completion: @escaping (CookieResult) -> Void
    ) {
        let end = min(start + Self.cookieBatchSize, cookies.count)
        guard start < end, !isStopped else { return completion(result) }
        // Shared by this batch's answers; answers after the timeout are ignored.
        final class Batch {
            var pending: Int
            var accepted = 0
            init(pending: Int) { self.pending = pending }
        }
        let batch = Batch(pending: end - start)
        Self.withTimeout({ done in
            for cookie in cookies[start..<end] {
                context.setCookie(Self.engineCookie(cookie), forURL: Self.url(for: cookie)) { success in
                    guard batch.pending > 0 else { return }
                    if success { batch.accepted += 1 }
                    batch.pending -= 1
                    if batch.pending == 0 { done() }
                }
            }
        }) { _ in
            var result = result
            result.attempted += end - start
            result.imported += batch.accepted
            result.unanswered += batch.pending
            batch.pending = 0
            self.setCookies(cookies, from: end, result: result, in: context, completion: completion)
        }
    }

    /// Runs `body`, which calls its `done` when the engine has answered; `completion`
    /// runs once (main thread): when `done` is first called, or after `engineTimeout`
    /// with `timedOut` true.
    private static func withTimeout(
        _ body: (_ done: @escaping () -> Void) -> Void, completion: @escaping (_ timedOut: Bool) -> Void
    ) {
        var finished = false
        let finish: (Bool) -> Void = { timedOut in
            guard !finished else { return }
            finished = true
            completion(timedOut)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + engineTimeout) { finish(true) }
        body { finish(false) }
    }

    /// The URL a cookie is set for: https or http (by its Secure flag), its host without
    /// the leading dot, and its path.
    static func url(for cookie: ImportedCookie) -> String {
        let host = cookie.host.hasPrefix(".") ? String(cookie.host.dropFirst()) : cookie.host
        let path = cookie.path.hasPrefix("/") ? cookie.path : "/" + cookie.path
        return "\(cookie.isSecure ? "https" : "http")://\(host)\(path)"
    }

    /// `domain` is set only for a domain cookie (".example.com"); a host-only cookie
    /// leaves it empty and belongs to the URL's host alone.
    static func engineCookie(_ cookie: ImportedCookie) -> UBCookie {
        let result = UBCookie(name: cookie.name, value: cookie.value)
        result.domain = cookie.host.hasPrefix(".") ? cookie.host : ""
        result.path = cookie.path.isEmpty ? "/" : cookie.path
        result.secure = cookie.isSecure
        result.httpOnly = cookie.isHTTPOnly
        result.expires = cookie.expires
        switch cookie.sameSite {
        case .unspecified: result.sameSite = .unspecified
        case .none: result.sameSite = .none
        case .lax: result.sameSite = .lax
        case .strict: result.sameSite = .strict
        }
        return result
    }

    // MARK: Helpers

    /// A browser's cookie key, or why there is none.
    private enum CookieKey {
        case key(Data)
        /// The Keychain has no Safe Storage item for the browser.
        case notFound
        /// The user said no (or cancelled) when macOS asked.
        case denied
        /// Any other Keychain error.
        case failed(OSStatus)
    }

    /// The key made from the browser's "Safe Storage" password, or why there is none.
    /// macOS shows its own prompt. In a smoke run: the fixture's password from the
    /// environment (none counts as denied), and the Keychain is never asked.
    private static func cookieKey(for source: ImportSource) -> CookieKey {
        if SmokeRunner.isConfigured {
            let password = ProcessInfo.processInfo.environment["USUN_SMOKE_IMPORT_PASSWORD"] ?? ""
            return password.isEmpty ? .denied : .key(ChromiumCookieCrypto.key(fromSafeStoragePassword: password))
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: source.keychainService,
            kSecAttrAccount as String: source.keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data, let password = String(data: data, encoding: .utf8), !password.isEmpty
            else { return .failed(errSecDecode) }
            return .key(ChromiumCookieCrypto.key(fromSafeStoragePassword: password))
        case errSecItemNotFound:
            return .notFound
        case errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed:
            return .denied
        default:
            return .failed(status)
        }
    }

    /// The chosen browsers, each once, in the order they first appear.
    private static func sources(of choices: [ImportChoice]) -> [ImportSource] {
        var seen: Set<ImportSource> = []
        return choices.map(\.source).filter { seen.insert($0).inserted }
    }

    /// The bytes of a copy of `file` (ImportFiles.withCopy: links followed, plain files
    /// only, the copy deleted afterwards). The browser's own file is never opened.
    private static func readCopy(of file: URL) throws -> Data {
        try ImportFiles.withCopy(of: file) { try Data(contentsOf: $0) }
    }

    /// A flag set once, read from any thread.
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false

        var isSet: Bool {
            lock.lock()
            defer { lock.unlock() }
            return value
        }

        func set() {
            lock.lock()
            value = true
            lock.unlock()
        }
    }

    /// An error in words: the system's own sentence for a file error ("The file “History”
    /// couldn’t be opened because there is no such file."), else the error's description.
    private static func describe(_ error: Error) -> String {
        (error as NSError).domain == NSCocoaErrorDomain ? error.localizedDescription : "\(error)"
    }

    /// "1 tab", "12 tabs", "5,210 cookies".
    static func counted(_ count: Int, _ noun: String, plural: String? = nil) -> String {
        let number = NumberFormatter.localizedString(from: NSNumber(value: count), number: .decimal)
        return "\(number) \(count == 1 ? noun : plural ?? noun + "s")"
    }
}
