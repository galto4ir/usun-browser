import Foundation

/// The rules of a page screenshot, without AppKit: its file name, which pixels a selection
/// covers, and how a page longer than one capture is sliced.
public enum Screenshot {
    /// "example.com 2026-12-22 at 14.05.09.png"; "Page …" for an address without a host.
    public static func fileName(url: String, date: Date, timeZone: TimeZone = .current) -> String {
        var site = URLComponents(string: url)?.host ?? ""
        if site.hasPrefix("www.") { site.removeFirst(4) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "\(site.isEmpty ? "Page" : site) \(formatter.string(from: date)).png"
    }

    /// The pixels of a picture of size `image`, shown at size `view`, under `selection`
    /// (top-left origin). Nil when it covers none.
    public static func crop(_ selection: CGRect, shownIn view: CGSize, image: CGSize) -> CGRect? {
        guard view.width > 0, view.height > 0, selection.width > 0, selection.height > 0 else { return nil }
        let x = image.width / view.width, y = image.height / view.height
        let pixels = CGRect(x: selection.minX * x, y: selection.minY * y,
                            width: selection.width * x, height: selection.height * y)
            .integral.intersection(CGRect(origin: .zero, size: image))
        return pixels.isNull || pixels.width < 1 || pixels.height < 1 ? nil : pixels
    }

    // MARK: Full page

    /// The longest side of one capture, in the screen's pixels: safely under the 16384 px
    /// GPU textures end at.
    static let maxSlicePixels: CGFloat = 8000
    /// The largest picture made (400 MB while it is joined).
    static let maxPixels: CGFloat = 100_000_000

    public struct Plan: Equatable, Sendable {
        /// Top to bottom, in points of the page.
        public var slices: [CGRect]
        /// 1: as sharp as the screen. Less for a page that would be too large so.
        public var scale: Double
        /// The page is larger than what the slices cover.
        public var isCut: Bool
    }

    /// How to capture a whole page of size `page` (points) on a screen of `pixelRatio`.
    public static func plan(page: CGSize, pixelRatio: CGFloat) -> Plan {
        let ratio = max(pixelRatio, 1)
        let side = (maxSlicePixels / ratio).rounded(.down)
        let width = min(page.width.rounded(.up), side)
        var height = page.height.rounded(.up)
        var isCut = page.width.rounded(.up) > width
        guard width > 0, height > 0 else { return Plan(slices: [], scale: 1, isCut: false) }
        var scale: CGFloat = 1
        if width * height * ratio * ratio > maxPixels {
            scale = 1 / ratio
            let most = (maxPixels / width).rounded(.down)
            if height > most {
                height = most
                isCut = true
            }
        }
        let slices = stride(from: 0, to: height, by: side).map {
            CGRect(x: 0, y: $0, width: width, height: min(side, height - $0))
        }
        return Plan(slices: slices, scale: scale, isCut: isCut)
    }
}
