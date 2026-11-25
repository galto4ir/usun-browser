import Foundation

/// Where Usun Browser keeps its data on disk.
/// Everything lives under one root so CEF's `root_cache_path` can contain every profile.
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

    public func profileDirectory(id: String) -> URL {
        profilesDirectory.appendingPathComponent(id, isDirectory: true)
    }

    public var database: URL {
        root.appendingPathComponent("app.sqlite")
    }

    public var cefLog: URL {
        root.appendingPathComponent("cef.log")
    }
}
