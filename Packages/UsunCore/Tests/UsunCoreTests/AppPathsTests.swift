import XCTest
@testable import UsunCore

final class AppPathsTests: XCTestCase {
    func testStandardRootIsInApplicationSupport() {
        let paths = AppPaths.standard(environment: [:])
        XCTAssertTrue(
            paths.root.path.hasSuffix("/Library/Application Support/Usun Browser"),
            paths.root.path
        )
    }

    func testDataRootCanBeOverriddenForTests() {
        let paths = AppPaths.standard(environment: ["USUN_DATA_ROOT": "/tmp/usun-test-root"])
        XCTAssertEqual(paths.root.path, "/tmp/usun-test-root")
    }

    func testEmptyOverrideIsIgnored() {
        let paths = AppPaths.standard(environment: ["USUN_DATA_ROOT": ""])
        XCTAssertTrue(paths.root.path.hasSuffix("/Usun Browser"))
    }

    func testChildPathsLiveInsideRoot() {
        let paths = AppPaths(root: URL(fileURLWithPath: "/r", isDirectory: true))
        XCTAssertEqual(paths.profilesDirectory.path, "/r/Profiles")
        XCTAssertEqual(paths.profileDirectory(id: "default").path, "/r/Profiles/default")
        XCTAssertEqual(paths.database.path, "/r/app.sqlite")
        XCTAssertEqual(paths.cefLog.path, "/r/cef.log")
    }
}
