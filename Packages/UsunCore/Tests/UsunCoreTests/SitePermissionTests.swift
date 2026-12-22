import XCTest
@testable import UsunCore

final class SitePermissionTests: XCTestCase {
    func testAnswersAreKeptPerProfileAndExactOrigin() throws {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        let first = try store.profilesCreatingDefault()[0].id
        try store.insertProfile(ProfileRecord(id: "p-0000work", name: "Work", icon: "💼", color: "#6366ff", position: 1))
        let permissions = store.permissions
        XCTAssertNil(try permissions.decision(.camera, origin: "https://a.example", profileID: first))
        try permissions.set(true, .camera, origin: "https://a.example", profileID: first)
        try permissions.set(false, .notifications, origin: "https://a.example", profileID: first)
        XCTAssertEqual(try permissions.decision(.camera, origin: "https://a.example", profileID: first), true)
        XCTAssertNil(try permissions.decision(.camera, origin: "http://a.example", profileID: first))
        XCTAssertNil(try permissions.decision(.camera, origin: "https://a.example", profileID: "p-0000work"))
        XCTAssertEqual(try permissions.sites(profileID: first),
                       [.init(origin: "https://a.example", allowed: [.camera: true, .notifications: false])])

        try permissions.set(false, .camera, origin: "https://a.example", profileID: first)
        XCTAssertEqual(try permissions.decision(.camera, origin: "https://a.example", profileID: first), false)
        try permissions.set(nil, .camera, origin: "https://a.example", profileID: first)
        XCTAssertNil(try permissions.decision(.camera, origin: "https://a.example", profileID: first))

        try permissions.set(true, .location, origin: "https://b.example", profileID: "p-0000work")
        try store.deleteProfile(id: "p-0000work")
        XCTAssertEqual(try permissions.sites(profileID: "p-0000work"), [])
    }

    func testRequestsReadAsASentence() {
        XCTAssertEqual(SitePermission.request([.camera, .microphone]), "use your camera and microphone")
        XCTAssertEqual(SitePermission.request([.notifications]), "send you notifications")
    }
}
