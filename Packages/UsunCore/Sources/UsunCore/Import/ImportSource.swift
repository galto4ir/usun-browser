import Foundation

/// A browser Usun can import from. Their data folders all live in
/// `~/Library/Application Support/`.
public enum ImportSource: String, CaseIterable, Sendable {
    case arc, chrome, brave, edge

    public var displayName: String {
        switch self {
        case .arc: return "Arc"
        case .chrome: return "Chrome"
        case .brave: return "Brave"
        case .edge: return "Microsoft Edge"
        }
    }

    /// The folder holding `Local State` and one folder per browser profile.
    public func dataFolder(in applicationSupport: URL) -> URL {
        switch self {
        case .arc: return applicationSupport.appendingPathComponent("Arc/User Data", isDirectory: true)
        case .chrome: return applicationSupport.appendingPathComponent("Google/Chrome", isDirectory: true)
        case .brave: return applicationSupport.appendingPathComponent("BraveSoftware/Brave-Browser", isDirectory: true)
        case .edge: return applicationSupport.appendingPathComponent("Microsoft Edge", isDirectory: true)
        }
    }

    /// The Keychain item holding the browser's "Safe Storage" password (its cookie key).
    public var keychainService: String {
        "\(keychainAccount) Safe Storage"
    }

    public var keychainAccount: String {
        switch self {
        case .arc: return "Arc"
        case .chrome: return "Chrome"
        case .brave: return "Brave"
        case .edge: return "Microsoft Edge"
        }
    }

    /// Used to check that the browser isn't running during an import.
    public var bundleIdentifier: String {
        switch self {
        case .arc: return "company.thebrowser.Browser"
        case .chrome: return "com.google.Chrome"
        case .brave: return "com.brave.Browser"
        case .edge: return "com.microsoft.edgemac"
        }
    }

    /// Arc's `StorableSidebar.json` (its Spaces and tabs); nil for the other browsers.
    /// The file may not exist.
    public func arcSidebarFile(in applicationSupport: URL) -> URL? {
        guard self == .arc else { return nil }
        return applicationSupport.appendingPathComponent("Arc/StorableSidebar.json")
    }

    /// Arc's `SidebarItemsFaviconCache` folder (next to the sidebar file): one 32 × 32 PNG
    /// per sidebar item, named `ArcSidebar.iconCacheName(forItemID:)`. nil for the other
    /// browsers. The folder may not exist.
    public func arcIconCacheFolder(in applicationSupport: URL) -> URL? {
        guard self == .arc else { return nil }
        return applicationSupport.appendingPathComponent("Arc/SidebarItemsFaviconCache", isDirectory: true)
    }

    /// The browsers installed here: those whose data folder has a `Local State` file.
    public static func available(in applicationSupport: URL) -> [ImportSource] {
        allCases.filter { source in
            let localState = source.dataFolder(in: applicationSupport).appendingPathComponent("Local State")
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: localState.path, isDirectory: &isDirectory)
                && !isDirectory.boolValue
        }
    }
}
