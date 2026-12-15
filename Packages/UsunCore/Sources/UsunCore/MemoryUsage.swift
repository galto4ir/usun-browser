import Foundation

/// How much memory the browser uses (`used`, every process of it) out of the Mac's RAM
/// (`total`), in bytes, and how it is written in the sidebar: "1.4 GB · 9% of 16 GB".
public struct MemoryUsage: Equatable, Sendable {
    public let used: UInt64
    public let total: UInt64

    public init(used: UInt64, total: UInt64) {
        self.used = used
        self.total = total
    }

    /// `used` as a share of `total`, 0...1 (0 when the total is unknown).
    public var share: Double {
        guard total > 0 else { return 0 }
        return min(1, Double(used) / Double(total))
    }

    /// "9%", or "<1%" for a share that would round to nothing.
    public var percentText: String {
        let percent = share * 100
        if used > 0, percent < 0.5 { return "<1%" }
        return "\(Int(percent.rounded()))%"
    }

    /// "1.4 GB · 9% of 16 GB".
    public var summary: String {
        "\(Self.format(used)) · \(percentText) of \(Self.format(total))"
    }

    /// Bytes as people read memory: whole megabytes below 1 GB ("820 MB"), then gigabytes
    /// with one decimal, without a trailing ".0" ("1.4 GB", "16 GB"). 1 GB = 2^30 bytes,
    /// as macOS counts RAM.
    public static func format(_ bytes: UInt64) -> String {
        let gigabytes = Double(bytes) / Double(1 << 30)
        guard gigabytes >= 1 else {
            return "\(Int((Double(bytes) / Double(1 << 20)).rounded(.down))) MB"
        }
        let tenths = (gigabytes * 10).rounded()
        if tenths.truncatingRemainder(dividingBy: 10) == 0 {
            return "\(Int(tenths / 10)) GB"
        }
        return String(format: "%.1f GB", tenths / 10)
    }

    /// `root` and every process under it, each once, given each process's children.
    public static func processTree(root: Int32, children: (Int32) -> [Int32]) -> [Int32] {
        var seen: Set<Int32> = [root]
        var order = [root]
        var index = 0
        while index < order.count {
            for child in children(order[index]) where seen.insert(child).inserted {
                order.append(child)
            }
            index += 1
        }
        return order
    }
}
