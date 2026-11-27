import Foundation

/// A profile's icon, as stored in the `icon` column: an emoji as itself, an SF Symbol as
/// "symbol:<name>" (for example "symbol:star.fill"), or nothing (""), which shows the first
/// letter of the profile's name in a circle.
public enum ProfileIcon: Equatable, Hashable, Sendable {
    case emoji(String)
    case symbol(String)
    case letter

    public static let symbolPrefix = "symbol:"

    public init(stored: String) {
        if stored.hasPrefix(Self.symbolPrefix) {
            let name = String(stored.dropFirst(Self.symbolPrefix.count))
            self = name.isEmpty ? .letter : .symbol(name)
        } else if stored.isEmpty {
            self = .letter
        } else {
            self = .emoji(stored)
        }
    }

    /// The value for the `icon` column.
    public var stored: String {
        switch self {
        case .emoji(let emoji): return emoji
        case .symbol(let name): return Self.symbolPrefix + name
        case .letter: return ""
        }
    }

    /// The symbols offered by the icon picker, in the order of Arc's picker. Filled forms
    /// where SF Symbols has one. A test checks each exists.
    public static let symbols = [
        "star.fill", "bookmark.fill", "heart.fill", "flag.fill", "bolt.fill", "triangle.fill",
        "asterisk", "bell.fill", "lightbulb.fill", "square.on.circle.fill", "square.grid.2x2.fill",
        "circle.grid.3x3.fill", "square.3.layers.3d", "cylinder.fill", "tray.fill", "doc.on.doc.fill",
        "folder.fill", "archivebox.fill", "calendar", "envelope.fill", "checkmark.square.fill",
        "doc.fill", "book.fill", "bubble.left.fill", "person.2.fill", "terminal.fill", "hammer.fill",
        "square.fill", "drop.fill", "circle.fill", "moon.fill", "sun.max.fill", "globe",
        "leaf.fill", "cloud.fill", "pawprint.fill", "basket.fill", "gift.fill", "bed.double.fill",
        "fork.knife", "dumbbell.fill", "airplane", "music.note", "paintpalette.fill", "video.fill",
        "bandage.fill", "chevron.left.forwardslash.chevron.right", "baseball.fill", "cloud",
        "map.fill", "flame.fill", "cart.fill", "graduationcap.fill", "briefcase.fill", "house.fill",
        "camera.fill", "gamecontroller.fill", "paperplane.fill", "key.fill", "tag.fill",
        "sparkles", "crown.fill", "cup.and.saucer.fill", "tortoise.fill",
    ]

    /// Arc icon names SF Symbols doesn't have, and the symbol used instead.
    public static let arcNameMapping = [
        "planet": "globe.americas.fill",
        "shapes": "square.on.circle.fill",
        "squares": "square.grid.2x2.fill",
        "dots": "circle.grid.3x3.fill",
        "layers": "square.3.layers.3d",
        "copies": "doc.on.doc.fill",
        "sun": "sun.max.fill",
        "bed": "bed.double.fill",
        "code": "chevron.left.forwardslash.chevron.right",
        "pizza": "fork.knife",
    ]

    /// The icon for Arc's `{"icon": "<name>"}`: the mapped symbol for names SF Symbols
    /// lacks, else "<name>.fill", else the name itself, whichever `exists` (the app passes
    /// `NSImage(systemSymbolName:)`). Nil when none exists, so the caller picks an emoji.
    public static func fromArc(_ name: String, exists: (String) -> Bool) -> ProfileIcon? {
        let isSymbolShaped = !name.isEmpty && name.utf8.count <= 100 && name.utf8.allSatisfy { b in
            (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x7A) || b == 0x2E
        } && !name.hasPrefix(".") && !name.contains("..")
        guard isSymbolShaped else { return nil }
        var candidates: [String] = []
        if let mapped = arcNameMapping[name] { candidates.append(mapped) }
        if !name.hasSuffix(".fill") { candidates.append(name + ".fill") }
        candidates.append(name)
        return candidates.first(where: exists).map { .symbol($0) }
    }
}
