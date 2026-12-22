import XCTest
@testable import UsunCore

final class DefaultBrowserPromptTests: XCTestCase {
    private let day: TimeInterval = 24 * 3600
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeStore() throws -> BrowserStore {
        let store = try BrowserStore(database: Database(path: ":memory:"))
        _ = try store.profilesCreatingDefault()
        return store
    }

    func testANewInstallIsAskedOnItsSecondLaunch() throws {
        let store = try makeStore()
        try DefaultBrowserPrompt.launched(store: store, isNewInstall: true)
        XCTAssertFalse(DefaultBrowserPrompt.isDue(in: store, now: start))
        try DefaultBrowserPrompt.launched(store: store, isNewInstall: false)
        XCTAssertTrue(DefaultBrowserPrompt.isDue(in: store, now: start))
    }

    func testAnOlderInstallIsAskedOnItsFirstLaunchWithTheQuestion() throws {
        let store = try makeStore()
        try DefaultBrowserPrompt.launched(store: store, isNewInstall: false)
        XCTAssertTrue(DefaultBrowserPrompt.isDue(in: store, now: start))
    }

    func testNotBeforeTheWelcomeIsFinished() throws {
        let store = try makeStore()
        try WelcomeState.launched(store: store, isNewInstall: true)
        try DefaultBrowserPrompt.launched(store: store, isNewInstall: false)
        XCTAssertFalse(DefaultBrowserPrompt.isDue(in: store, now: start))
        try WelcomeState.clear(store: store)
        XCTAssertTrue(DefaultBrowserPrompt.isDue(in: store, now: start))
    }

    func testAskedAgainOnceAfterTwoWeeks() throws {
        let store = try makeStore()
        try DefaultBrowserPrompt.launched(store: store, isNewInstall: false)
        try DefaultBrowserPrompt.asked(store: store, now: start)
        XCTAssertFalse(DefaultBrowserPrompt.isDue(in: store, now: start + 13 * day))
        XCTAssertTrue(DefaultBrowserPrompt.isDue(in: store, now: start + 14 * day))
        try DefaultBrowserPrompt.asked(store: store, now: start + 14 * day)
        XCTAssertFalse(DefaultBrowserPrompt.isDue(in: store, now: start + 400 * day))
    }

    func testOnlyAnInstalledAppCanBeTheDefault() {
        XCTAssertTrue(DefaultBrowserPrompt.isInstalled(path: "/Applications/Usun Browser.app"))
        XCTAssertFalse(DefaultBrowserPrompt.isInstalled(path: "/Volumes/Usun Browser/Usun Browser.app"))
        XCTAssertFalse(DefaultBrowserPrompt.isInstalled(path: "/private/var/folders/x/T/AppTranslocation/1/d/Usun Browser.app"))
    }

    func testIncomingLinks() throws {
        for good in ["https://example.com/a?b", "HTTP://example.com", "file:///tmp/a.html", "file:///tmp/a.HTM"] {
            XCTAssertTrue(IncomingLink.isAllowed(try XCTUnwrap(URL(string: good))), good)
        }
        for bad in ["javascript:alert(1)", "data:text/html,x", "chrome://settings", "file:///etc/passwd", "https:///x", "mailto:a@b.c"] {
            XCTAssertFalse(IncomingLink.isAllowed(try XCTUnwrap(URL(string: bad))), bad)
        }
    }
}
