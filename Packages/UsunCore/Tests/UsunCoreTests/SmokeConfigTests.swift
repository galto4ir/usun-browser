import XCTest
@testable import UsunCore

final class SmokeConfigTests: XCTestCase {
    private let full = [
        "USUN_SMOKE_URL": "file:///tmp/smoke.html",
        "USUN_SMOKE_TITLE": "Usun Smoke OK",
        "USUN_SMOKE_OUT": "/tmp/out.json",
    ]

    func testNilWhenNotConfigured() {
        XCTAssertNil(SmokeConfig(environment: [:]))
        XCTAssertNil(SmokeConfig(environment: ["USUN_SMOKE_URL": "file:///tmp/x.html"]))
    }

    func testParsesEnvironment() throws {
        let config = try XCTUnwrap(SmokeConfig(environment: full))
        XCTAssertEqual(config.url.absoluteString, "file:///tmp/smoke.html")
        XCTAssertEqual(config.expectedTitle, "Usun Smoke OK")
        XCTAssertEqual(config.output.path, "/tmp/out.json")
        XCTAssertEqual(config.timeout, 30)
    }

    func testCustomTimeout() throws {
        var env = full
        env["USUN_SMOKE_TIMEOUT"] = "5"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).timeout, 5)
    }

    func testInvalidTimeoutsFallBackToDefault() throws {
        for bad in ["abc", "-5", "0", "inf", "nan"] {
            var env = full
            env["USUN_SMOKE_TIMEOUT"] = bad
            XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).timeout, 30, bad)
        }
    }

    func testWritesSortedJSON() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        var env = full
        env["USUN_SMOKE_OUT"] = dir.appendingPathComponent("r.json").path
        let config = try XCTUnwrap(SmokeConfig(environment: env))

        try config.write(.init(ok: true, title: "Usun Smoke OK", url: "file:///tmp/smoke.html", elapsedMs: 42))

        let text = try String(contentsOf: config.output, encoding: .utf8)
        XCTAssertEqual(text, #"{"elapsedMs":42,"ok":true,"title":"Usun Smoke OK","url":"file:\/\/\/tmp\/smoke.html"}"#)
    }

    func testScenarioDefaultsToPage() throws {
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: full)).scenario, .page)
    }

    func testParsesSessionScenarios() throws {
        var env = full
        env["USUN_SMOKE_SCENARIO"] = "session-write"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .sessionWrite)
        env["USUN_SMOKE_SCENARIO"] = "session-check"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .sessionCheck)
    }

    func testParsesSplitViewScenarios() throws {
        var env = full
        env["USUN_SMOKE_SCENARIO"] = "split-view-write"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .splitViewWrite)
        env["USUN_SMOKE_SCENARIO"] = "split-view-check"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .splitViewCheck)
    }

    func testUnknownScenarioIsAConfigurationError() {
        var env = full
        env["USUN_SMOKE_SCENARIO"] = "nonsense"
        XCTAssertNil(SmokeConfig(environment: env))
    }

    func testParsesDevToolsScenario() throws {
        var env = full
        env["USUN_SMOKE_SCENARIO"] = "devtools"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .devtools)
        env["USUN_SMOKE_SCENARIO"] = "devtools-dock"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .devtoolsDock)
        env["USUN_SMOKE_SCENARIO"] = "devtools-close"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .devtoolsClose)
        env["USUN_SMOKE_SCENARIO"] = "passwords"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .passwords)
        env["USUN_SMOKE_SCENARIO"] = "extensions"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .extensions)
        env["USUN_SMOKE_SCENARIO"] = "permissions"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .permissions)
        env["USUN_SMOKE_SCENARIO"] = "sidebar-drag"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .sidebarDrag)
    }

    func testParsesProfileScenarios() throws {
        var env = full
        env["USUN_SMOKE_SCENARIO"] = "profiles-write"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .profilesWrite)
        env["USUN_SMOKE_SCENARIO"] = "profiles-check"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .profilesCheck)
    }

    func testParsesCommandBarScenario() throws {
        var env = full
        env["USUN_SMOKE_SCENARIO"] = "command-bar"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .commandBar)
    }

    func testParsesImportScenario() throws {
        var env = full
        env["USUN_SMOKE_SCENARIO"] = "import"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .importBrowser)
    }

    func testParsesImportCheckScenario() throws {
        var env = full
        env["USUN_SMOKE_SCENARIO"] = "import-check"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .importCheck)
    }

    func testParsesBlockingScenario() throws {
        var env = full
        env["USUN_SMOKE_SCENARIO"] = "blocking"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .blocking)
    }

    func testParsesBenchScenarioAndHold() throws {
        var env = full
        env["USUN_SMOKE_SCENARIO"] = "bench"
        env["USUN_SMOKE_HOLD"] = "7"
        let config = try XCTUnwrap(SmokeConfig(environment: env))
        XCTAssertEqual(config.scenario, .bench)
        XCTAssertEqual(config.hold, 7)
        env["USUN_SMOKE_HOLD"] = "nonsense"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).hold, 0)
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: full)).hold, 0)
    }

    func testParsesWelcomeScenarios() throws {
        var env = full
        env["USUN_SMOKE_SCENARIO"] = "welcome"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .welcome)
        env["USUN_SMOKE_SCENARIO"] = "welcome-check"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .welcomeCheck)
        env["USUN_SMOKE_SCENARIO"] = "welcome-fresh"
        XCTAssertEqual(try XCTUnwrap(SmokeConfig(environment: env)).scenario, .welcomeFresh)
    }
}
