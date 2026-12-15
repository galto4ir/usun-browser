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

    func testASplitWithTooFewFractionsDoesNotCrash() {
        let layout = SplitLayout.split(.row, [.pane("a"), .pane("b"), .pane("c")], [0.5])
        let frames = SplitFrames.compute(layout, in: CGRect(x: 0, y: 0, width: 312, height: 100), gap: 6)
        XCTAssertEqual(frames.panes.map(\.tabID), ["a", "b", "c"])
        // 300 without gaps: a takes its 0.5; b takes an equal third; c the rest.
        XCTAssertEqual(frames.panes[0].rect.width, 150)
        XCTAssertEqual(frames.panes[1].rect.width, 100)
        XCTAssertEqual(frames.panes[2].rect.width, 50)
    }

    func testPanesAndDividersStayInsideTinyBounds() {
        let layout = SplitLayout.split(.row, [.pane("a"), .pane("b"), .pane("c")], [0.34, 0.33, 0.33])
        let bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
        let frames = SplitFrames.compute(layout, in: bounds, gap: 6)
        for rect in frames.panes.map(\.rect) + frames.dividers.map(\.rect) {
            XCTAssertTrue(bounds.contains(rect), "\(rect) is outside \(bounds)")
        }
    }

    func testANonZeroOriginOnBothAxes() {
        let layout = SplitLayout.split(.column, [.pane("a"), .pane("b")], [0.5, 0.5])
        let frames = SplitFrames.compute(layout, in: CGRect(x: 10, y: 20, width: 100, height: 206), gap: 6)
        XCTAssertEqual(frames.panes[0].rect, CGRect(x: 10, y: 20, width: 100, height: 100))
        XCTAssertEqual(frames.panes[1].rect, CGRect(x: 10, y: 126, width: 100, height: 100))
        XCTAssertEqual(frames.dividers[0].rect, CGRect(x: 10, y: 120, width: 100, height: 6))
        let row = SplitLayout.split(.row, [.pane("a"), .pane("b")], [0.5, 0.5])
        let rowFrames = SplitFrames.compute(row, in: CGRect(x: 10, y: 20, width: 206, height: 50), gap: 6)
        XCTAssertEqual(rowFrames.panes[1].rect, CGRect(x: 116, y: 20, width: 100, height: 50))
        XCTAssertEqual(rowFrames.dividers[0].rect, CGRect(x: 110, y: 20, width: 6, height: 50))
    }

    func testTheLastChildAbsorbsRounding() {
        let layout = SplitLayout.split(.row, [.pane("a"), .pane("b")], [0.5, 0.5])
        let frames = SplitFrames.compute(layout, in: CGRect(x: 0, y: 0, width: 807, height: 10), gap: 6)
        XCTAssertEqual(frames.panes[0].rect.width, 401)
        XCTAssertEqual(frames.dividers[0].rect.width, 6)
        XCTAssertEqual(frames.panes[1].rect.width, 400)
        XCTAssertEqual(frames.panes[1].rect.maxX, 807)
    }

    func testDividersAtTheSameDepthAreSortedByPathThenIndex() {
        let layout = SplitLayout.split(.row, [
            .split(.column, [.pane("a"), .pane("b"), .pane("c")], [0.3, 0.3, 0.4]),
            .split(.column, [.pane("d"), .pane("e")], [0.5, 0.5]),
        ], [0.5, 0.5])
        let frames = SplitFrames.compute(layout, in: CGRect(x: 0, y: 0, width: 206, height: 206), gap: 6)
        XCTAssertEqual(frames.dividers.map(\.path), [[], [0], [0], [1]])
        XCTAssertEqual(frames.dividers.map(\.index), [0, 0, 1, 0])
    }

    func testDropEdgeBoundaries() {
        let rect = CGRect(x: 0, y: 0, width: 400, height: 200)
        XCTAssertEqual(SplitFrames.dropEdge(at: CGPoint(x: 100, y: 100), in: rect), .left, "exactly 25% is an edge")
        XCTAssertNil(SplitFrames.dropEdge(at: CGPoint(x: 101, y: 100), in: rect))
        XCTAssertNil(SplitFrames.dropEdge(at: CGPoint(x: 400, y: 100), in: rect), "maxX is outside")
    }
}
