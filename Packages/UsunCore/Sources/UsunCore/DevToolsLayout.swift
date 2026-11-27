import Foundation

/// Where DevTools open: docked on one side of the page inside the browser window, or in a
/// window of their own. The raw values are DevTools' own names for its dock states.
public enum DevToolsDock: String, Sendable, CaseIterable, Equatable {
    case right
    case bottom
    case left
    case undocked

    public var isDocked: Bool { self != .undocked }
}

/// The app's DevTools placement: where they open. One for the whole app (all profiles and
/// windows), kept in the settings table. The size of docked DevTools is not here: DevTools
/// resize themselves (their own splitter) and remember it with their other settings.
public struct DevToolsLayout: Equatable, Sendable {
    /// Where DevTools open next.
    public var dock: DevToolsDock
    /// The docked side ⇧⌘D goes back to from a separate window.
    public var lastDockedSide: DevToolsDock

    public init(dock: DevToolsDock = .right, lastDockedSide: DevToolsDock = .right) {
        self.dock = dock
        self.lastDockedSide = lastDockedSide.isDocked ? lastDockedSide : .right
    }

    /// Remembers `dock` as the place to open DevTools (and the docked side for ⇧⌘D).
    public mutating func choose(_ dock: DevToolsDock) {
        self.dock = dock
        if dock.isDocked { lastDockedSide = dock }
    }

    /// ⇧⌘D, as in Chrome: from docked to a separate window, and back to the last side.
    public func toggled(from current: DevToolsDock) -> DevToolsDock {
        current.isDocked ? .undocked : lastDockedSide
    }

    // MARK: Settings

    /// The settings table's keys and values for this layout.
    public var settings: [String: String] {
        [
            SettingKey.devToolsDock: dock.rawValue,
            SettingKey.devToolsLastDockedSide: lastDockedSide.rawValue,
        ]
    }

    /// Reads a layout from settings (`value(key)`); missing or unreadable values keep
    /// their defaults.
    public init(settings value: (String) -> String?) {
        self.init()
        if let dock = value(SettingKey.devToolsDock).flatMap(DevToolsDock.init(rawValue:)) {
            self.dock = dock
        }
        if let side = value(SettingKey.devToolsLastDockedSide).flatMap(DevToolsDock.init(rawValue:)),
           side.isDocked {
            lastDockedSide = side
        }
    }
}

extension SettingKey {
    public static let devToolsDock = "devTools.dock"
    public static let devToolsLastDockedSide = "devTools.lastDockedSide"
}
