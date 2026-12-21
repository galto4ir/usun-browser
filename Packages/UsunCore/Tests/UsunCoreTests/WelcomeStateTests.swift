import XCTest
@testable import UsunCore

final class WelcomeStateTests: XCTestCase {
    private func makeStore() throws -> BrowserStore {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        _ = try store.profilesCreatingDefault()
        return store
    }

    func testAnExistingInstallIsNeverPending() throws {
        let store = try makeStore()
        XCTAssertFalse(WelcomeState.isPending(in: store))
        try WelcomeState.launched(store: store, isNewInstall: false)
        XCTAssertFalse(WelcomeState.isPending(in: store))
    }

    func testANewInstallIsPendingUntilCleared() throws {
        let store = try makeStore()
        try WelcomeState.launched(store: store, isNewInstall: true)
        XCTAssertTrue(WelcomeState.isPending(in: store))
        // A relaunch (no longer new) keeps it pending: the flow wasn't finished.
        try WelcomeState.launched(store: store, isNewInstall: false)
        XCTAssertTrue(WelcomeState.isPending(in: store))
        try WelcomeState.clear(store: store)
        XCTAssertFalse(WelcomeState.isPending(in: store))
        XCTAssertNil(try store.setting(WelcomeState.pendingKey))
    }
}
