import XCTest
@testable import UsunCore

final class SplitLayoutTests: XCTestCase {
    /// "a", "row(a b)", "row(a column(b c))", fractions left out.
    private func describe(_ layout: SplitLayout?) -> String {
        guard let layout else { return "nil" }
        switch layout {
        case .pane(let id): return id
        case .split(let axis, let children, _):
            return "\(axis.rawValue)(\(children.map { describe($0) }.joined(separator: " ")))"
        }
    }

    private func fractions(_ layout: SplitLayout?) -> [Double] {
        if case .split(_, _, let fractions) = layout { return fractions }
        return []
    }

    func testSplittingAPaneMakesTwoHalves() {
        let layout = SplitLayout.pane("a").inserting("b", beside: "a", edge: .right)
        XCTAssertEqual(describe(layout), "row(a b)")
        XCTAssertEqual(fractions(layout), [0.5, 0.5])
        XCTAssertEqual(describe(SplitLayout.pane("a").inserting("b", beside: "a", edge: .left)), "row(b a)")
        XCTAssertEqual(describe(SplitLayout.pane("a").inserting("b", beside: "a", edge: .top)), "column(b a)")
        XCTAssertEqual(describe(SplitLayout.pane("a").inserting("b", beside: "a", edge: .bottom)), "column(a b)")
    }

    func testTheSameAxisJoinsAsASiblingAndHalvesThePane() {
        let layout = SplitLayout.pane("a").inserting("b", beside: "a", edge: .right)?
            .inserting("c", beside: "b", edge: .right)
        XCTAssertEqual(describe(layout), "row(a b c)")
        XCTAssertEqual(fractions(layout), [0.5, 0.25, 0.25])
    }

    func testTheOtherAxisNests() {
        let layout = SplitLayout.pane("a").inserting("b", beside: "a", edge: .right)?
            .inserting("c", beside: "b", edge: .bottom)
        XCTAssertEqual(describe(layout), "row(a column(b c))")
        XCTAssertEqual(layout?.tabIDs, ["a", "b", "c"])
    }

    func testAtMostFourPanesAndNoDuplicates() {
        var layout: SplitLayout? = .pane("a")
        for id in ["b", "c", "d"] { layout = layout?.inserting(id, beside: "a", edge: .right) }
        XCTAssertEqual(layout?.paneCount, 4)
        XCTAssertNil(layout?.inserting("e", beside: "a", edge: .bottom), "a fifth pane is refused")
        XCTAssertNil(SplitLayout.pane("a").inserting("a", beside: "a", edge: .right), "a tab is never in two panes")
        XCTAssertNil(SplitLayout.pane("a").inserting("b", beside: "x", edge: .right), "no such pane")
    }

    func testSmallPanesAreKeptAtTheMinimum() {
        // a 0.5, then b and c take a quarter each; d halves c to 0.125, then everyone is clamped.
        let layout = SplitLayout.pane("a").inserting("b", beside: "a", edge: .right)?
            .inserting("c", beside: "b", edge: .right)?.inserting("d", beside: "c", edge: .right)
        let shares = fractions(layout)
        XCTAssertEqual(shares.reduce(0, +), 1, accuracy: 1e-9)
        XCTAssertTrue(shares.allSatisfy { $0 >= SplitLayout.minFraction - 1e-9 }, "\(shares)")
    }

    func testRemovingGivesTheShareToTheOthersAndCollapses() {
        let three = SplitLayout.split(.row, [.pane("a"), .pane("b"), .pane("c")], [0.5, 0.25, 0.25])
        let two = three.removing("b")
        XCTAssertEqual(describe(two), "row(a c)")
        XCTAssertEqual(fractions(two)[0], 0.5 / 0.75, accuracy: 1e-9)
        XCTAssertEqual(describe(two?.removing("c")), "a", "a split of one is its child")
        XCTAssertNil(SplitLayout.pane("a").removing("a"))
        XCTAssertEqual(three.removing("x"), three)
    }

    func testRemovingFlattensTheSameAxis() {
        // row(a column(row(b c) d)) minus d is row(a row(b c)): flattened to row(a b c).
        let layout = SplitLayout.split(.row, [
            .pane("a"),
            .split(.column, [.split(.row, [.pane("b"), .pane("c")], [0.5, 0.5]), .pane("d")], [0.5, 0.5]),
        ], [0.5, 0.5])
        let removed = layout.removing("d")
        XCTAssertEqual(describe(removed), "row(a b c)")
        XCTAssertEqual(fractions(removed), [0.5, 0.25, 0.25])
    }

    func testMovingADividerKeepsBothSidesAtTheMinimum() {
        let layout = SplitLayout.split(.row, [.pane("a"), .pane("b")], [0.5, 0.5])
        let moved = fractions(layout.movingDivider(at: [], index: 0, by: 0.2))
        XCTAssertEqual(moved[0], 0.7, accuracy: 1e-9)
        XCTAssertEqual(moved[1], 0.3, accuracy: 1e-9)
        let far = fractions(layout.movingDivider(at: [], index: 0, by: 0.9))
        XCTAssertEqual(far[0], 0.85, accuracy: 1e-9)
        XCTAssertEqual(far[1], 0.15, accuracy: 1e-9)
        // A nested split: path [1] is the column on the right.
        let nested = SplitLayout.split(.row, [.pane("a"), .split(.column, [.pane("b"), .pane("c")], [0.5, 0.5])], [0.5, 0.5])
        XCTAssertEqual(fractions(nested.movingDivider(at: [1], index: 0, by: -0.1).child(at: [1])), [0.4, 0.6])
        XCTAssertEqual(nested.movingDivider(at: [7], index: 0, by: 0.1), nested, "a wrong path changes nothing")
    }

    func testEqualizing() {
        let layout = SplitLayout.split(.row, [.pane("a"), .pane("b"), .pane("c")], [0.6, 0.2, 0.2])
        let equal = fractions(layout.equalizing(at: []))
        XCTAssertEqual(equal.count, 3)
        for share in equal { XCTAssertEqual(share, 1.0 / 3, accuracy: 1e-9) }
    }

    func testReadingOrderNeighbours() {
        let layout = SplitLayout.split(.row, [.pane("a"), .split(.column, [.pane("b"), .pane("c")], [0.5, 0.5])], [0.5, 0.5])
        XCTAssertEqual(layout.neighbor(of: "a", offset: 1), "b")
        XCTAssertEqual(layout.neighbor(of: "c", offset: -1), "b")
        XCTAssertNil(layout.neighbor(of: "c", offset: 1), "no wrapping")
        XCTAssertNil(layout.neighbor(of: "a", offset: -1))
        XCTAssertNil(layout.neighbor(of: "x", offset: 1))
    }

    func testJSONRoundTripAndValidation() {
        let layout = SplitLayout.split(.row, [.pane("a"), .split(.column, [.pane("b"), .pane("c")], [0.3, 0.7])], [0.5, 0.5])
        XCTAssertEqual(SplitLayout(json: layout.json), layout)
        XCTAssertNil(SplitLayout(json: "nonsense"))
        XCTAssertNil(SplitLayout(json: #"{"axis":"row","children":[],"fractions":[]}"#), "empty split")
        XCTAssertNil(SplitLayout(json: #"{"axis":"row","children":[{"pane":"a"},{"pane":"b"}],"fractions":[1]}"#), "counts differ")
        XCTAssertNil(SplitLayout(json: #"{"axis":"row","children":[{"pane":"a"},{"pane":"b"}],"fractions":[1,0]}"#), "a share of 0")
        XCTAssertNil(SplitLayout(json: #"{"axis":"row","children":[{"pane":"a"},{"pane":"a"}],"fractions":[0.5,0.5]}"#), "a tab twice")
        XCTAssertNil(SplitLayout(json: #"{"axis":"diagonal","children":[{"pane":"a"},{"pane":"b"}],"fractions":[0.5,0.5]}"#))
    }

    func testRepairKeepsOnlyTheGivenTabsAndAddsMissingOnes() {
        let layout = SplitLayout.split(.row, [.pane("a"), .pane("gone"), .pane("b")], [0.4, 0.2, 0.4])
        XCTAssertEqual(describe(layout.repaired(keeping: ["a", "b", "new"])), "row(a b new)")
        XCTAssertEqual(describe(SplitLayout.pane("x").repaired(keeping: ["a", "b"])), "row(a b)", "nothing kept: a row")
        XCTAssertEqual(SplitLayout.pane("x").repaired(keeping: ["a", "b", "c", "d", "e"])?.paneCount, 4)
        XCTAssertNil(SplitLayout.pane("x").repaired(keeping: []))
        XCTAssertEqual(describe(SplitLayout.row(["a", "b", "c"])), "row(a b c)")
    }

    func testANonFiniteDividerMoveChangesNothing() {
        let layout = SplitLayout.split(.row, [.pane("a"), .pane("b")], [0.5, 0.5])
        XCTAssertEqual(layout.movingDivider(at: [], index: 0, by: .nan), layout)
        XCTAssertEqual(layout.movingDivider(at: [], index: 0, by: .infinity), layout)
        XCTAssertEqual(layout.movingDivider(at: [], index: 0, by: -.infinity), layout)
    }

    func testStoredLayoutsAreValidatedHarder() {
        let pane = { (id: String) in #"{"pane":"\#(id)"}"# }
        let five = (1...5).map { pane("t\($0)") }.joined(separator: ",")
        XCTAssertNil(SplitLayout(json: #"{"axis":"row","children":[\#(five)],"fractions":[0.2,0.2,0.2,0.2,0.2]}"#), "5 panes")
        XCTAssertNil(SplitLayout(json: pane("")), "empty id")
        XCTAssertNil(SplitLayout(json: pane(SplitLayout.placeholderID)), "placeholder")
        XCTAssertNil(SplitLayout(json: #"{"pane":"a","axis":"row","children":[{"pane":"b"},{"pane":"c"}],"fractions":[0.5,0.5]}"#), "both kinds")
        let nested = SplitLayout(json: #"{"axis":"row","children":[{"axis":"row","children":[{"pane":"a"},{"pane":"b"}],"fractions":[0.5,0.5]},{"pane":"c"}],"fractions":[0.5,0.5]}"#)
        XCTAssertEqual(nested, .split(.row, [.pane("a"), .pane("b"), .pane("c")], [0.25, 0.25, 0.5]))
    }

    func testRowAndRepairDropDuplicatesAndCap() {
        XCTAssertEqual(describe(SplitLayout.row(["a", "b", "a"])), "row(a b)")
        XCTAssertEqual(SplitLayout.row(["a", "b", "c", "d", "e", "f"])?.paneCount, 4)
        XCTAssertEqual(describe(SplitLayout.pane("x").repaired(keeping: ["a", "a"])), "a")
    }

    func testJSONIsStable() {
        XCTAssertEqual(SplitLayout.split(.row, [.pane("a"), .pane("b")], [0.5, 0.5]).json,
                       #"{"axis":"row","children":[{"pane":"a"},{"pane":"b"}],"fractions":[0.5,0.5]}"#)
    }
}
