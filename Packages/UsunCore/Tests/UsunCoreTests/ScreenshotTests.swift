import XCTest
@testable import UsunCore

final class ScreenshotTests: XCTestCase {
    // MARK: File name

    private func name(_ url: String) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        // 2026-12-22 14:05:09 UTC
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 14, minute: 5, second: 9))!
        return Screenshot.fileName(url: url, date: date, timeZone: calendar.timeZone)
    }

    func testFileNameHasTheSiteAndTime() {
        XCTAssertEqual(name("https://example.com/a/b?c=d"), "example.com 2026-12-22 at 14.05.09.png")
        XCTAssertEqual(name("https://www.example.com/"), "example.com 2026-12-22 at 14.05.09.png")
    }

    func testFileNameWithoutAHost() {
        XCTAssertEqual(name("file:///tmp/x.html"), "Page 2026-12-22 at 14.05.09.png")
        XCTAssertEqual(name(""), "Page 2026-12-22 at 14.05.09.png")
    }

    // MARK: Crop

    func testCropScalesToPixels() {
        let crop = Screenshot.crop(CGRect(x: 10, y: 20, width: 30, height: 40),
                                   shownIn: CGSize(width: 100, height: 200), image: CGSize(width: 200, height: 400))
        XCTAssertEqual(crop, CGRect(x: 20, y: 40, width: 60, height: 80))
    }

    func testCropStaysInsideThePicture() {
        let crop = Screenshot.crop(CGRect(x: -10, y: 150, width: 500, height: 500),
                                   shownIn: CGSize(width: 100, height: 200), image: CGSize(width: 200, height: 400))
        XCTAssertEqual(crop, CGRect(x: 0, y: 300, width: 200, height: 100))
    }

    func testCropOfNothingIsNil() {
        let size = CGSize(width: 100, height: 100)
        XCTAssertNil(Screenshot.crop(CGRect(x: 200, y: 0, width: 10, height: 10), shownIn: size, image: size))
        XCTAssertNil(Screenshot.crop(CGRect(x: 0, y: 0, width: 0, height: 10), shownIn: size, image: size))
        XCTAssertNil(Screenshot.crop(CGRect(x: 0, y: 0, width: 10, height: 10), shownIn: .zero, image: size))
    }

    // MARK: Long pages

    func testShortPageIsOneSlice() {
        let plan = Screenshot.plan(page: CGSize(width: 1000, height: 1500), pixelRatio: 2)
        XCTAssertEqual(plan, .init(slices: [CGRect(x: 0, y: 0, width: 1000, height: 1500)], scale: 1, isCut: false))
    }

    func testLongPageIsSlicedWithoutGaps() {
        let plan = Screenshot.plan(page: CGSize(width: 1000, height: 10_000.4), pixelRatio: 2)
        XCTAssertGreaterThan(plan.slices.count, 1)
        XCTAssertEqual(plan.scale, 1)
        XCTAssertFalse(plan.isCut)
        var y: CGFloat = 0
        for slice in plan.slices {
            XCTAssertEqual(slice.minY, y)
            XCTAssertLessThanOrEqual(slice.height * 2, Screenshot.maxSlicePixels)
            y = slice.maxY
        }
        XCTAssertEqual(y, 10_001)
    }

    func testVeryLongPageDropsTo1x() {
        // 2000 x 60000 px is 120 megapixels at 2x, 30 at 1x.
        let plan = Screenshot.plan(page: CGSize(width: 1000, height: 30_000), pixelRatio: 2)
        XCTAssertEqual(plan.scale, 0.5)
        XCTAssertFalse(plan.isCut)
        XCTAssertEqual(plan.slices.last?.maxY, 30_000)
    }

    func testEndlessPageIsCut() {
        let plan = Screenshot.plan(page: CGSize(width: 1000, height: 1_000_000), pixelRatio: 2)
        XCTAssertTrue(plan.isCut)
        XCTAssertEqual(plan.slices.last?.maxY, 100_000)
    }

    func testVeryWidePageIsCut() {
        let plan = Screenshot.plan(page: CGSize(width: 50_000, height: 500), pixelRatio: 2)
        XCTAssertTrue(plan.isCut)
        XCTAssertEqual(plan.slices.first?.width, Screenshot.maxSlicePixels / 2)
    }

    func testEmptyPageHasNoSlices() {
        XCTAssertTrue(Screenshot.plan(page: .zero, pixelRatio: 2).slices.isEmpty)
    }
}
