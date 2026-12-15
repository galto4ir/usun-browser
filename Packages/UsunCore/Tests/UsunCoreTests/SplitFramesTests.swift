import CoreGraphics
import XCTest
@testable import UsunCore

final class SplitFramesTests: XCTestCase {
    func testOnePaneFillsTheBounds() {
        let frames = SplitFrames.compute(.pane("a"), in: CGRect(x: 0, y: 0, width: 800, height: 600), gap: 6)
        XCTAssertEqual(frames.panes.map(\.tabID), ["a"])
        XCTAssertEqual(frames.panes[0].rect, CGRect(x: 0, y: 0, width: 800, height: 600))
        XCTAssertTrue(frames.dividers.isEmpty)
    }

    func testARowSharesTheWidthMinusTheGaps() {
        let layout = SplitLayout.split(.row, [.pane("a"), .pane("b")], [0.25, 0.75])
        let frames = SplitFrames.compute(layout, in: CGRect(x: 0, y: 0, width: 806, height: 600), gap: 6)
        XCTAssertEqual(frames.panes[0].rect, CGRect(x: 0, y: 0, width: 200, height: 600))
        XCTAssertEqual(frames.panes[1].rect, CGRect(x: 206, y: 0, width: 600, height: 600))
        XCTAssertEqual(frames.dividers.count, 1)
        let divider = frames.dividers[0]
        XCTAssertEqual(divider.rect, CGRect(x: 200, y: 0, width: 6, height: 600))
        XCTAssertEqual(divider.path, [])
        XCTAssertEqual(divider.index, 0)
        XCTAssertEqual(divider.axis, .row)
        XCTAssertEqual(divider.length, 800, "the split's length without gaps: a drag's points over this are its share")
    }

    func testAColumnStacksTopToBottomAndNestedPathsAreGiven() {
        // Top-left origin: the first child of a column is at the top (y = 0).
        let layout = SplitLayout.split(.row, [.pane("a"), .split(.column, [.pane("b"), .pane("c")], [0.5, 0.5])], [0.5, 0.5])
        let frames = SplitFrames.compute(layout, in: CGRect(x: 0, y: 0, width: 406, height: 206), gap: 6)
        XCTAssertEqual(frames.panes.map(\.tabID), ["a", "b", "c"])
        XCTAssertEqual(frames.panes[1].rect, CGRect(x: 206, y: 0, width: 200, height: 100))
        XCTAssertEqual(frames.panes[2].rect, CGRect(x: 206, y: 106, width: 200, height: 100))
        XCTAssertEqual(frames.dividers.map(\.path), [[], [1]])
        XCTAssertEqual(frames.dividers[1].rect, CGRect(x: 206, y: 100, width: 200, height: 6))
    }

    func testPaneAtAPoint() {
        let layout = SplitLayout.split(.row, [.pane("a"), .pane("b")], [0.5, 0.5])
        let frames = SplitFrames.compute(layout, in: CGRect(x: 0, y: 0, width: 206, height: 100), gap: 6)
        XCTAssertEqual(frames.pane(at: CGPoint(x: 10, y: 10)), "a")
        XCTAssertEqual(frames.pane(at: CGPoint(x: 150, y: 10)), "b")
        XCTAssertNil(frames.pane(at: CGPoint(x: 103, y: 10)), "the gap is a divider")
        XCTAssertEqual(frames.divider(at: CGPoint(x: 103, y: 10))?.index, 0)
    }

    func testDropEdgeIsTheNearestQuarter() {
        let rect = CGRect(x: 0, y: 0, width: 400, height: 200)
        XCTAssertEqual(SplitFrames.dropEdge(at: CGPoint(x: 20, y: 100), in: rect), .left)
        XCTAssertEqual(SplitFrames.dropEdge(at: CGPoint(x: 390, y: 100), in: rect), .right)
        XCTAssertEqual(SplitFrames.dropEdge(at: CGPoint(x: 200, y: 10), in: rect), .top, "top-left origin")
        XCTAssertEqual(SplitFrames.dropEdge(at: CGPoint(x: 200, y: 190), in: rect), .bottom)
        XCTAssertNil(SplitFrames.dropEdge(at: CGPoint(x: 200, y: 100), in: rect), "the middle is not an edge")
        XCTAssertNil(SplitFrames.dropEdge(at: CGPoint(x: 500, y: 100), in: rect))
        XCTAssertEqual(SplitFrames.dropEdge(at: CGPoint(x: 10, y: 10), in: rect), .left, "a corner: the nearer edge, relative to size")
    }
}
