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

    /// Removes the profile's icons whose host is not in `hosts` (any case), and returns how
    /// many it removed. Only icon files (`<sha256>.png`) are touched. A profile without
    /// icons, or an invalid profile id, removes nothing.
    @discardableResult
    public func removeIcons(keepingHosts hosts: Set<String>, profileID: String) throws -> Int {
        guard AppPaths.isValidProfileID(profileID) else { return 0 }
        let folder = root.appendingPathComponent(profileID, isDirectory: true)
        guard FileManager.default.fileExists(atPath: folder.path) else { return 0 }
        let kept = Set(hosts.map { Self.fileName(forHost: $0.lowercased()) })
        var removed = 0
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path)
        where name.hasSuffix(".png") && name.count == 64 + 4 && !kept.contains(name) {
            try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            removed += 1
        }
        return removed
    }

    /// Where `url`'s icon is kept, or nil for a URL without an http or https host or an
    /// invalid profile id.
    func fileURL(forURL url: String, profileID: String) -> URL? {
        guard AppPaths.isValidProfileID(profileID), let host = Self.host(of: url) else { return nil }
        return root.appendingPathComponent(profileID, isDirectory: true).appendingPathComponent(Self.fileName(forHost: host))
    }

    static func fileName(forHost host: String) -> String {
        SHA256.hash(data: Data(host.utf8)).map { String(format: "%02x", $0) }.joined() + ".png"
    }

    /// The host an icon is kept under: `url`'s, lowercased, for http and https URLs only.
    public static func host(of url: String) -> String? {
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
