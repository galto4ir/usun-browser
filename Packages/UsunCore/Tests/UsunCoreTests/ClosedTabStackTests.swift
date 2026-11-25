import XCTest
@testable import UsunCore

final class ClosedTabStackTests: XCTestCase {
    private func tab(_ id: String, url: String? = nil) -> TabRecord {
        let date = Date(timeIntervalSinceReferenceDate: 0)
        return TabRecord(id: id, profileID: "personal", url: url ?? "https://example.com/\(id)",
                         lastActive: date, created: date)
    }

    func testPopsNewestFirst() {
        var stack = ClosedTabStack()
        stack.push(tab("a"))
        stack.push(tab("b"))
        XCTAssertEqual(stack.pop()?.id, "b")
        XCTAssertEqual(stack.pop()?.id, "a")
        XCTAssertNil(stack.pop())
        XCTAssertTrue(stack.isEmpty)
    }

    func testBlankTabsAreNotRemembered() {
        var stack = ClosedTabStack()
        stack.push(tab("blank", url: "about:blank"))
        stack.push(tab("empty", url: ""))
        XCTAssertTrue(stack.isEmpty)
    }

    func testKeepsOnlyTheNewestUpToTheLimit() {
        var stack = ClosedTabStack(limit: 2)
        stack.push(tab("a"))
        stack.push(tab("b"))
        stack.push(tab("c"))
        XCTAssertEqual(stack.pop()?.id, "c")
        XCTAssertEqual(stack.pop()?.id, "b")
        XCTAssertNil(stack.pop())
    }
}
