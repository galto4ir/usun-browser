import Foundation

/// Where DevTools open: docked on one side of the page inside the browser window, or in a
/// window of their own. The raw values are DevTools' own names for its dock states.
public enum DevToolsDock: String, Sendable, CaseIterable, Equatable {
    case right
    case bottom
    case left
    case undocked

    public var isDocked: Bool { self != .undocked }
    /// Docked beside the page (DevTools' width is what can be resized), not below it.
    public var isVertical: Bool { self == .right || self == .left }
}

/// The app's DevTools placement: where they open and how big docked DevTools are on each
/// side. One for the whole app (all profiles and windows), kept in the settings table.
public struct DevToolsLayout: Equatable, Sendable {
    /// Where DevTools open next.
    public var dock: DevToolsDock
    /// The docked side ⇧⌘D goes back to from a separate window.
    public var lastDockedSide: DevToolsDock
    /// Docked DevTools' width (right, left) or height (bottom), in points.
    public var sizes: [DevToolsDock: Double]

    public static let defaultSizes: [DevToolsDock: Double] = [.right: 480, .left: 480, .bottom: 320]
    /// DevTools never get smaller than this when docked, nor does the page.
    public static let minimumDevToolsWidth: Double = 240
    public static let minimumDevToolsHeight: Double = 140
    public static let minimumPageWidth: Double = 200
    public static let minimumPageHeight: Double = 120

    public init(dock: DevToolsDock = .right, lastDockedSide: DevToolsDock = .right,
                sizes: [DevToolsDock: Double] = DevToolsLayout.defaultSizes) {
        self.dock = dock
        self.lastDockedSide = lastDockedSide.isDocked ? lastDockedSide : .right
        self.sizes = sizes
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

    /// The remembered size for a docked side.
    public func size(for side: DevToolsDock) -> Double {
        sizes[side] ?? Self.defaultSizes[side] ?? 400
    }

    /// The size docked DevTools get in a content area `available` points wide (right,
    /// left) or tall (bottom): `requested`, kept within the minimums of DevTools and the
    /// page. When both minimums don't fit, they share the space.
    public static func clamp(_ requested: Double, side: DevToolsDock, available: Double) -> Double {
        let minimumDevTools = side.isVertical ? minimumDevToolsWidth : minimumDevToolsHeight
        let minimumPage = side.isVertical ? minimumPageWidth : minimumPageHeight
        guard available > 0 else { return 0 }
        guard available >= minimumDevTools + minimumPage else {
            return (available * minimumDevTools / (minimumDevTools + minimumPage)).rounded()
        }
        return min(max(requested, minimumDevTools), available - minimumPage).rounded()
    }

    // MARK: Settings

    /// The settings table's keys and values for this layout.
    public var settings: [String: String] {
        var values = [
            SettingKey.devToolsDock: dock.rawValue,
            SettingKey.devToolsLastDockedSide: lastDockedSide.rawValue,
        ]
        for side in [DevToolsDock.right, .bottom, .left] {
            values[SettingKey.devToolsSize(side)] = String(Int(size(for: side).rounded()))
        }
        return values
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
        for side in [DevToolsDock.right, .bottom, .left] {
            if let size = value(SettingKey.devToolsSize(side)).flatMap(Double.init), size.isFinite, size > 0 {
                sizes[side] = size
            }
        }
    }
}

extension SettingKey {
    public static let devToolsDock = "devTools.dock"
    public static let devToolsLastDockedSide = "devTools.lastDockedSide"
    public static func devToolsSize(_ side: DevToolsDock) -> String {
        "devTools.size.\(side.rawValue)"
    }
}
