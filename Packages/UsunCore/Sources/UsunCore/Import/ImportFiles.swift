import Foundation

/// How the importer touches another browser's files: never in place, only through a
/// private copy that is deleted afterwards.
public enum ImportFiles {
    public enum Error: Swift.Error, Equatable {
        /// The file (after following links) is a folder or something else that isn't a
        /// plain file, or its copy isn't one: it is not read.
        case notARegularFile
    }

    /// What every temporary folder of copies is called: "usun-import-<UUID>".
    static let copyFolderPrefix = "usun-import-"

    /// Runs `body` on a copy of `file` in a new private temporary folder, with the
    /// `-wal`, `-shm` and `-journal` files next to it (they hold SQLite's latest
    /// commits). The folder is deleted afterwards, whether `body` throws or not.
    ///
    /// Links are followed first, so it is the real file that is copied (with the sidecar
    /// files next to the real file, where SQLite keeps them), and `body` only runs if the
    /// copy is a plain file: it can never be handed a link back to the browser's own
    /// file. Throws if `file` is missing or isn't a plain file.
    public static func withCopy<T>(of file: URL, _ body: (URL) throws -> T) throws -> T {
        let files = FileManager.default
        let folder = files.temporaryDirectory
            .appendingPathComponent(copyFolderPrefix + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: folder) }
        let source = file.resolvingSymlinksInPath()
        let copy = folder.appendingPathComponent(file.lastPathComponent)
        try copyRegularFile(at: source, to: copy)
        for suffix in ["-wal", "-shm", "-journal"] {
            let sidecar = URL(fileURLWithPath: source.path + suffix)
            guard files.fileExists(atPath: sidecar.path) else { continue }
            try copyRegularFile(at: sidecar.resolvingSymlinksInPath(), to: URL(fileURLWithPath: copy.path + suffix))
        }
        return try body(copy)
    }

    /// Deletes the "usun-import-*" folders of copies left in `temporaryDirectory` (by an
    /// import that was killed before it could clean up). Called at launch and before each
    /// import; nothing else in the folder is touched, and errors are ignored.
    public static func removeStaleCopies(in temporaryDirectory: URL = FileManager.default.temporaryDirectory) {
        let files = FileManager.default
        guard let names = try? files.contentsOfDirectory(atPath: temporaryDirectory.path) else { return }
        for name in names where name.hasPrefix(copyFolderPrefix) {
            let item = temporaryDirectory.appendingPathComponent(name)
            guard (try? files.attributesOfItem(atPath: item.path)[.type] as? FileAttributeType) == .typeDirectory else {
                continue
            }
            try? files.removeItem(at: item)
        }
    }

    /// Copies the plain file `source` to `copy` and checks that the copy is a plain file
    /// too (were `source` swapped for a link meanwhile, the copy would be that link).
    private static func copyRegularFile(at source: URL, to copy: URL) throws {
        let files = FileManager.default
        guard try isRegularFile(source) else { throw Error.notARegularFile }
        try files.copyItem(at: source, to: copy)
        guard try isRegularFile(copy) else {
            try? files.removeItem(at: copy)
            throw Error.notARegularFile
        }
    }

    /// Whether the item itself (links are not followed) is a plain file. Throws if there
    /// is nothing at `url`.
    private static func isRegularFile(_ url: URL) throws -> Bool {
        try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeRegular
    }
}
