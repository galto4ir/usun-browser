import XCTest
@testable import UsunCore

final class MemoryUsageTests: XCTestCase {
    private let mb: UInt64 = 1 << 20
    private let gb: UInt64 = 1 << 30

    func testSmallAmountsAreInWholeMegabytes() {
        XCTAssertEqual(MemoryUsage.format(0), "0 MB")
        XCTAssertEqual(MemoryUsage.format(820 * mb + 300_000), "820 MB")
        XCTAssertEqual(MemoryUsage.format(1023 * mb), "1023 MB")
    }

    func testGigabytesHaveOneDecimalUnlessWhole() {
        XCTAssertEqual(MemoryUsage.format(gb), "1 GB")
        XCTAssertEqual(MemoryUsage.format(gb + 410 * mb), "1.4 GB")
        XCTAssertEqual(MemoryUsage.format(16 * gb), "16 GB")
        XCTAssertEqual(MemoryUsage.format(gb * 19 / 2), "9.5 GB")
    }

    func testShareAndSummary() {
        let usage = MemoryUsage(used: gb + 410 * mb, total: 16 * gb)
        XCTAssertEqual(usage.share, 0.088, accuracy: 0.001)
        XCTAssertEqual(usage.percentText, "9%")
        XCTAssertEqual(usage.summary, "1.4 GB · 9% of 16 GB")
    }

    func testTinyShareIsLessThanOnePercent() {
        let usage = MemoryUsage(used: 50 * mb, total: 16 * gb)
        XCTAssertEqual(usage.percentText, "<1%")
    }

    func testShareIsClampedAndSafeWithoutTotal() {
        XCTAssertEqual(MemoryUsage(used: 5, total: 0).share, 0)
        XCTAssertEqual(MemoryUsage(used: 20 * gb, total: 16 * gb).share, 1)
    }

    func testProcessTreeCollectsEveryDescendantOnce() {
        // 1 → 2, 3; 3 → 4; 4 → 3 (a cycle must not loop forever)
        let children: [Int32: [Int32]] = [1: [2, 3], 3: [4], 4: [3]]
        let all = MemoryUsage.processTree(root: 1) { children[$0] ?? [] }
        XCTAssertEqual(all.sorted(), [1, 2, 3, 4])
    }
}
