import Foundation

/// What a site may ask for.
public enum SitePermission: String, CaseIterable, Sendable, Identifiable {
    case notifications, camera, microphone, location, clipboard

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .notifications: "Notifications"
        case .camera: "Camera"
        case .microphone: "Microphone"
        case .location: "Location"
        case .clipboard: "Clipboard"
        }
    }

    /// Completes "example.com wants to …".
    public var request: String {
        switch self {
        case .notifications: "send you notifications"
        case .camera: "use your camera"
        case .microphone: "use your microphone"
        case .location: "know your location"
        case .clipboard: "see what you copied"
        }
    }

    /// "use your camera and use your microphone".
    public static func request(_ kinds: [SitePermission]) -> String {
        kinds == [.camera, .microphone] ? "use your camera and microphone"
            : kinds.map(\.request).joined(separator: " and ")
    }
}

/// The user's answers to sites' requests, per profile and exact origin (LoginOrigin).
/// No row: the site has to ask.
public final class SitePermissionStore {
    public struct Site: Equatable, Sendable, Identifiable {
        public let origin: String
        public let allowed: [SitePermission: Bool]
        public var id: String { origin }
    }

    static let schema = """
        CREATE TABLE IF NOT EXISTS site_permissions (
            profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
            origin TEXT NOT NULL,
            kind TEXT NOT NULL,
            allowed INTEGER NOT NULL,
            PRIMARY KEY (profile_id, origin, kind)
        ) WITHOUT ROWID
        """

    private let database: Database

    init(database: Database) {
        self.database = database
    }

    /// True: allowed, false: blocked, nil: ask.
    public func decision(_ kind: SitePermission, origin: String, profileID: String) throws -> Bool? {
        try database.query("SELECT allowed FROM site_permissions WHERE profile_id = ? AND origin = ? AND kind = ?",
                           [.text(profileID), .text(origin), .text(kind.rawValue)]).first?.integer("allowed").map { $0 != 0 }
    }

    /// nil forgets the answer: the site has to ask again.
    public func set(_ allowed: Bool?, _ kind: SitePermission, origin: String, profileID: String) throws {
        if let allowed {
            try database.query("INSERT OR REPLACE INTO site_permissions (profile_id, origin, kind, allowed) VALUES (?, ?, ?, ?)",
                               [.text(profileID), .text(origin), .text(kind.rawValue), .integer(allowed ? 1 : 0)])
        } else {
            try database.query("DELETE FROM site_permissions WHERE profile_id = ? AND origin = ? AND kind = ?",
                               [.text(profileID), .text(origin), .text(kind.rawValue)])
        }
    }

    /// Every site with an answer, by origin.
    public func sites(profileID: String) throws -> [Site] {
        var sites: [String: [SitePermission: Bool]] = [:]
        for row in try database.query("SELECT origin, kind, allowed FROM site_permissions WHERE profile_id = ?", [.text(profileID)]) {
            guard let origin = row.text("origin"), let kind = row.text("kind").flatMap(SitePermission.init), let allowed = row.integer("allowed")
            else { continue }
            sites[origin, default: [:]][kind] = allowed != 0
        }
        return sites.map { Site(origin: $0.key, allowed: $0.value) }.sorted { $0.origin < $1.origin }
    }
}
