import XCTest
@testable import UsunCore

final class IncognitoTests: XCTestCase {
    func testStoreHasOnlyTheIncognitoProfile() throws {
        let store = try BrowserStore.incognito()
        XCTAssertEqual(try store.profiles(), [.incognito])
        XCTAssertEqual(try store.profilesCreatingDefault(), [.incognito])
    }

    func testStoresShareNothing() throws {
        let first = try BrowserStore.incognito()
        let second = try BrowserStore.incognito()
        let id = ProfileRecord.incognito.id
        try first.permissions.set(true, .camera, origin: "https://example.com", profileID: id)
        XCTAssertEqual(try first.permissions.decision(.camera, origin: "https://example.com", profileID: id), true)
        XCTAssertNil(try second.permissions.decision(.camera, origin: "https://example.com", profileID: id))
    }

    func testNoRealProfileIsIncognito() {
        XCTAssertTrue(ProfileRecord.isIncognito(ProfileRecord.incognito.id))
        XCTAssertFalse(ProfileRecord.isIncognito(ProfileRecord.firstProfile.id))
        XCTAssertFalse(ProfileRecord.isIncognito(ProfileRecord.newID()))
    }
}
