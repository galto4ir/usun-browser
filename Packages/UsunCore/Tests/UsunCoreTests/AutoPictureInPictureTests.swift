import XCTest
@testable import UsunCore

final class AutoPictureInPictureTests: XCTestCase {
    func testFirstLookOnlyReturns() {
        var pip = AutoPictureInPicture()
        let change = pip.update(seeing: ["a"])
        XCTAssertEqual(change.leaving, [])
        XCTAssertEqual(change.returning, ["a"])
    }

    func testSwitchingTabLeavesOldAndReturnsNew() {
        var pip = AutoPictureInPicture()
        _ = pip.update(seeing: ["a"])
        let change = pip.update(seeing: ["b"])
        XCTAssertEqual(change.leaving, ["a"])
        XCTAssertEqual(change.returning, ["b"])
    }

    func testFocusWithinASplitChangesNothing() {
        var pip = AutoPictureInPicture()
        _ = pip.update(seeing: ["a", "b"])
        let change = pip.update(seeing: ["b", "a"])
        XCTAssertEqual(change, .init(leaving: [], returning: []))
    }

    func testLeavingTheSplitLeavesEveryPane() {
        var pip = AutoPictureInPicture()
        _ = pip.update(seeing: ["a", "b"])
        XCTAssertEqual(pip.update(seeing: ["c"]).leaving, ["a", "b"])
    }

    func testWindowOutOfFrontSeesNothing() {
        XCTAssertEqual(AutoPictureInPicture.seenTabs(shown: ["a", "b"], windowInFront: false), [])
        XCTAssertEqual(AutoPictureInPicture.seenTabs(shown: ["a"], windowInFront: true), ["a"])
    }

    func testAppSwitchAwayAndBack() {
        var pip = AutoPictureInPicture()
        _ = pip.update(seeing: ["a"])
        XCTAssertEqual(pip.update(seeing: AutoPictureInPicture.seenTabs(shown: ["a"], windowInFront: false)).leaving, ["a"])
        XCTAssertEqual(pip.update(seeing: AutoPictureInPicture.seenTabs(shown: ["a"], windowInFront: true)).returning, ["a"])
    }

    func testTurnedOffNothingLeavesButReturnsStillHappen() {
        var pip = AutoPictureInPicture()
        _ = pip.update(seeing: ["a"])
        let change = pip.update(seeing: ["b"], enabled: false)
        XCTAssertEqual(change.leaving, [])
        XCTAssertEqual(change.returning, ["b"])
        XCTAssertEqual(pip.seen, ["b"])
    }

    func testSettingIsOnUnlessFalse() {
        XCTAssertTrue(AutoPictureInPicture.isEnabled(nil))
        XCTAssertTrue(AutoPictureInPicture.isEnabled("true"))
        XCTAssertFalse(AutoPictureInPicture.isEnabled("false"))
    }
}
