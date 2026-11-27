import CryptoKit
import Foundation

/// Site icons kept on disk, so tabs that haven't loaded (restored or imported) show their
/// icon. One PNG per host and profile: `<root>/<profileID>/<sha256(host)>.png`, where the
/// root is `AppPaths.favicons`. Only http and https pages have icons here; the host is used
/// as it is (lowercased, "www." kept). Nothing is fetched from the network.
public struct FaviconCache: Sendable {
    /// Icons larger than this are refused (they are at most 64 × 64 pixels).
    public static let maximumSize = 64 * 1024
    static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// The icon saved for `url`'s host, or nil (none, not an http or https URL, or the file
    /// isn't a PNG of at most `maximumSize`).
    public func pngData(forURL url: String, profileID: String) -> Data? {
        guard let file = fileURL(forURL: url, profileID: profileID),
              let data = try? Data(contentsOf: file), Self.isAcceptable(data) else { return nil }
        return data
    }

    /// Saves `data` as the icon for `url`'s host. Returns false, writing nothing, if it is
    /// not a PNG (by its 8-byte signature), is larger than `maximumSize`, `url` is not an
    /// http or https URL, or the same icon is already saved. Throws if it can't be written.
    @discardableResult
    public func store(_ data: Data, forURL url: String, profileID: String) throws -> Bool {
        guard Self.isAcceptable(data), let file = fileURL(forURL: url, profileID: profileID) else { return false }
        if let existing = try? Data(contentsOf: file), existing == data { return false }
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try data.write(to: file, options: .atomic)
        return true
    }

    /// Removes the profile's icons (its folder). Nothing to remove is not an error.
    public func removeProfile(_ profileID: String) throws {
        guard AppPaths.isValidProfileID(profileID) else { return }
        let folder = root.appendingPathComponent(profileID, isDirectory: true)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.removeItem(at: folder)
    }

    /// Where `url`'s icon is kept, or nil for a URL without an http or https host or an
    /// invalid profile id.
    func fileURL(forURL url: String, profileID: String) -> URL? {
        guard AppPaths.isValidProfileID(profileID), let host = Self.host(of: url) else { return nil }
        let digest = SHA256.hash(data: Data(host.utf8)).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent(profileID, isDirectory: true).appendingPathComponent(digest + ".png")
    }

    static func host(of url: String) -> String? {
        guard let components = URLComponents(string: url),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else { return nil }
        return host.lowercased()
    }

    /// Whether `data` can be kept: a PNG (by its signature) of at most `maximumSize` bytes.
    public static func isAcceptable(_ data: Data) -> Bool {
        data.count <= maximumSize && data.count >= pngSignature.count && data.prefix(pngSignature.count).elementsEqual(pngSignature)
    }
}
