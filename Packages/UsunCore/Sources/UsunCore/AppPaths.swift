import Foundation

/// Where Usun Browser keeps its data on disk.
/// App data (database, CEF log) lives in `root`; each profile is a folder in `Profiles/`,
/// which is also CEF's `root_cache_path` (see `cefRootCachePath`).
public struct AppPaths: Sendable, Equatable {
    public static let appFolderName = "Usun Browser"
    /// Environment variable that moves all data elsewhere (used by tests and the smoke test).
    public static let dataRootVariable = "USUN_DATA_ROOT"

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public static func standard(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> AppPaths {
        if let override = environment[dataRootVariable], !override.isEmpty {
            return AppPaths(root: URL(fileURLWithPath: override, isDirectory: true))
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return AppPaths(root: support.appendingPathComponent(appFolderName, isDirectory: true))
    }

    public var profilesDirectory: URL {
        root.appendingPathComponent("Profiles", isDirectory: true)
    }

    /// CEF's `root_cache_path`. CEF only stores a profile on disk when the profile's folder
    /// is a direct child of this path (otherwise the profile silently stays in memory),
    /// so profiles live in `Profiles/` and the root is `Profiles/` itself.
    public var cefRootCachePath: URL { profilesDirectory }

    /// Folder names Chromium itself uses inside `cefRootCachePath` (lowercased; APFS
    /// compares names case-insensitively). Names with spaces ("System Profile",
    /// "Safe Browsing", ...) can't collide because ids never contain spaces.
    static let reservedProfileIDs: Set<String> = [
        "default", "guest", "system",
        "dictionaries", "variations", "browsermetrics", "crashpad",
        "shadercache", "grshadercache", "graphitedawncache", "soda",
        "component_crx_cache", "extensions_crx_cache", "segmentation_platform",
        "optimization_guide_model_store", "hyphen-data", "ondeviceheadsuggestmodel",
        "certificaterevocation", "chromefeaturestate", "gpupersistentcache",
        "nativemessaginghosts", "optguidepredictionmodels", "optimizationguidemodelsmanifest",
    ]

    /// Profile ids become directory names, so only a safe subset is allowed:
    /// 1–64 characters from `[A-Za-z0-9_-]`, not one of Chromium's own folder names,
    /// and not shaped like Chromium's multi-profile folders ("Profile 1", "Profile-2", ...).
    public static func isValidProfileID(_ id: String) -> Bool {
        guard !id.isEmpty, id.utf8.count <= 64, id.utf8.allSatisfy({ b in
            (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x2D || b == 0x5F
        }) else { return false }
        let lower = id.lowercased()
        if reservedProfileIDs.contains(lower) { return false }
        if lower.hasPrefix("profile") {
            var rest = lower.dropFirst("profile".count)
            if rest.first == "-" { rest = rest.dropFirst() }
            if !rest.isEmpty && rest.allSatisfy({ $0.isASCII && $0.isNumber }) { return false }
        }
        return true
    }

    public func profileDirectory(id: String) -> URL {
        precondition(AppPaths.isValidProfileID(id), "invalid profile id: \(id)")
        return profilesDirectory.appendingPathComponent(id, isDirectory: true)
    }

    public var database: URL {
        root.appendingPathComponent("app.sqlite")
    }

    public var cefLog: URL {
        root.appendingPathComponent("cef.log")
    }

    /// One line per crash (CrashLog).
    public var crashLog: URL {
        root.appendingPathComponent("crashes.log")
    }

    /// Exists while the app runs (RunMarker): found at a start, the last run crashed.
    public var runMarker: URL {
        root.appendingPathComponent("running")
    }

    /// The site icon cache (`FaviconCache`): one folder per profile.
    public var favicons: URL {
        root.appendingPathComponent("Favicons", isDirectory: true)
    }

    /// The folders in `Profiles/` to remove at launch: those of profiles the user deleted
    /// (`pendingDeletions`, recorded by `BrowserStore.deleteProfile`; Chromium may keep a
    /// profile's files open until it quits, so they go at the next launch) that have no
    /// profile row. A folder is never removed just because its profile has no row: after
    /// the database is reset, every profile but the first has none, and their folders
    /// still hold the user's logins and cookies.
    public static func profileFoldersToRemove(
        pendingDeletions: [String], existingIDs: Set<String>, folderNames: [String]
    ) -> [String] {
        let pending = Set(pendingDeletions)
        return folderNames.filter { name in
            pending.contains(name) && isValidProfileID(name) && !existingIDs.contains(name)
        }
        .sorted()
    }
}
