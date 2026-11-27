import Foundation

/// A folder in a profile's Pinned section. Folders nest: `parentID` is the folder it is in,
/// or nil at the top level. The tabs and folders in one parent share one position sequence.
public struct FolderRecord: Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var profileID: String
    public var parentID: String?
    public var title: String
    /// Order within its parent, among the tabs and folders there, 0-based.
    public var position: Int
    /// Whether the sidebar shows its contents.
    public var isOpen: Bool

    public init(
        id: String = FolderRecord.newID(),
        profileID: String,
        parentID: String? = nil,
        title: String,
        position: Int = 0,
        isOpen: Bool = true
    ) {
        self.id = id
        self.profileID = profileID
        self.parentID = parentID
        self.title = title
        self.position = position
        self.isOpen = isOpen
    }

    public static func newID() -> String {
        UUID().uuidString.lowercased()
    }
}
