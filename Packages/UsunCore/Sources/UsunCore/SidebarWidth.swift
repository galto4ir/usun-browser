import Foundation

/// The sidebar's width in points, which the user drags (as in Arc): kept between
/// `minimum` and `maximum`, in whole points, saved as a setting (SettingKey.sidebarWidth).
public enum SidebarWidth {
    public static let standard: Double = 280
    public static let minimum: Double = 200
    public static let maximum: Double = 480

    public static func clamp(_ width: Double) -> Double {
        min(maximum, max(minimum, width.rounded()))
    }

    /// The saved setting, or the standard width when there is none or it can't be read.
    public static func parse(_ saved: String?) -> Double {
        guard let saved, let value = Double(saved), value.isFinite else { return standard }
        return clamp(value)
    }

    public static func format(_ width: Double) -> String {
        String(Int(clamp(width)))
    }
}
