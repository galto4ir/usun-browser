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

    /// Profile ids become directory names, so only a safe subset is allowed.
    public static func isValidProfileID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 64 && id.utf8.allSatisfy { b in
            (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x2D || b == 0x5F
        }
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
}
