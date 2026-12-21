import Foundation
import XCTest
@testable import UsunCore

final class CrashReportTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private let date = Date(timeIntervalSince1970: 1_766_300_000)  // 2025-12-21 06:53:20 UTC

    private func report(_ kind: CrashReport.Kind) -> CrashReport {
        CrashReport(date: date, kind: kind, appVersion: "0.1.0 (1)", systemVersion: "macOS 26.6.2", architecture: "arm64")
    }

    // MARK: Page crashes

    func testPageStatusNamesAndWhichCount() {
        XCTAssertEqual(PageCrashStatus(rawValue: 2), .crashed)
        XCTAssertEqual(PageCrashStatus.crashed.description, "crashed")
        XCTAssertEqual(PageCrashStatus.outOfMemory.description, "ran out of memory")
        XCTAssertTrue(PageCrashStatus.crashed.isCrash)
        XCTAssertTrue(PageCrashStatus.abnormal.isCrash)
        // Ended on purpose (Task Manager, memory): not a crash worth a report.
        XCTAssertFalse(PageCrashStatus.killed.isCrash)
        XCTAssertFalse(PageCrashStatus.evictedForMemory.isCrash)
    }

    func testPageHostKeepsOnlyTheHost() {
        XCTAssertEqual(CrashReport.host(of: "https://www.example.com/private/path?token=abc"), "www.example.com")
        XCTAssertNil(CrashReport.host(of: "about:blank"))
        XCTAssertNil(CrashReport.host(of: ""))
    }

    func testPageLogLine() {
        let line = report(.page(host: "example.com", status: .crashed, code: 11)).logLine
        XCTAssertTrue(line.hasPrefix("2025-12-21T06:53:20Z"), line)
        XCTAssertTrue(line.contains("page crashed"), line)
        XCTAssertTrue(line.contains("example.com"), line)
        XCTAssertTrue(line.contains("code 11"), line)
        XCTAssertTrue(line.contains("Usun 0.1.0 (1)"), line)
        XCTAssertFalse(line.contains("\n"))
    }

    func testPageIssueLink() throws {
        let url = report(.page(host: "example.com", status: .crashed, code: 11)).issueURL
        let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.host, "github.com")
        XCTAssertEqual(parts.path, "/galto4ir/usun-browser/issues/new")
        let title = try XCTUnwrap(parts.queryItems?.first { $0.name == "title" }?.value)
        let body = try XCTUnwrap(parts.queryItems?.first { $0.name == "body" }?.value)
        XCTAssertEqual(title, "Page crash on example.com")
        XCTAssertTrue(body.contains("0.1.0 (1)"), body)
        XCTAssertTrue(body.contains("macOS 26.6.2"), body)
        XCTAssertTrue(body.contains("arm64"), body)
        XCTAssertTrue(body.contains("crashed (code 11)"), body)
        XCTAssertTrue(body.contains("What were you doing"), body)
    }

    // MARK: App crashes

    private let ips = """
    {"app_name":"Usun Browser","timestamp":"2026-12-21 14:30:54.00 +0800","app_version":"0.1.0","bug_type":"309","os_version":"macOS 26.6.2 (25G83)","name":"Usun Browser"}
    {
      "exception" : {"type" : "EXC_BAD_ACCESS", "signal" : "SIGSEGV"},
      "usedImages" : [
        {"name" : "Usun Browser", "path" : "/Users/someone/Applications/Usun Browser.app/Contents/MacOS/Usun Browser"},
        {"name" : "libsystem_c.dylib", "path" : "/usr/lib/system/libsystem_c.dylib"}
      ],
      "threads" : [
        {"frames" : [{"imageIndex" : 1, "symbol" : "idle"}]},
        {"triggered" : true, "frames" : [
          {"imageIndex" : 1, "symbol" : "abort"},
          {"imageIndex" : 0, "imageOffset" : 4096},
          {"imageIndex" : 0, "symbol" : "AppDelegate.openFirstWindow()"}
        ]}
      ]
    }
    """

    func testParsesAnAppCrashFile() throws {
        let parsed = try XCTUnwrap(AppCrashFile.parse(ips))
        XCTAssertEqual(parsed.appName, "Usun Browser")
        XCTAssertEqual(parsed.exception, "EXC_BAD_ACCESS (SIGSEGV)")
        // The crashed thread's frames, by image name and symbol; never a file path.
        XCTAssertEqual(parsed.frames, [
            "libsystem_c.dylib  abort",
            "Usun Browser  +4096",
            "Usun Browser  AppDelegate.openFirstWindow()",
        ])
    }

    func testRejectsOtherFiles() {
        XCTAssertNil(AppCrashFile.parse("not json"))
        XCTAssertNil(AppCrashFile.parse("{\"app_name\":\"x\"}"))
    }

    func testAppIssueLinkHasTheFrames() throws {
        let parsed = try XCTUnwrap(AppCrashFile.parse(ips))
        let url = report(.app(exception: parsed.exception, frames: parsed.frames)).issueURL
        let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let title = try XCTUnwrap(parts.queryItems?.first { $0.name == "title" }?.value)
        let body = try XCTUnwrap(parts.queryItems?.first { $0.name == "body" }?.value)
        XCTAssertEqual(title, "App crash: EXC_BAD_ACCESS (SIGSEGV)")
        XCTAssertTrue(body.contains("AppDelegate.openFirstWindow()"), body)
        XCTAssertFalse(body.contains("/Users/someone"), body)
    }

    func testFindsTheNewestCrashFileOfTheAppAfterADate() throws {
        let fm = FileManager.default
        func write(_ name: String, _ text: String, at date: Date) throws -> URL {
            let url = folder.appendingPathComponent(name)
            try text.write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
            return url
        }
        let start = Date(timeIntervalSince1970: 1_000_000)
        _ = try write("Usun Browser-2026-12-20-100000.ips", ips, at: start.addingTimeInterval(-60))  // before
        let newest = try write("Usun Browser-2026-12-21-100000.ips", ips, at: start.addingTimeInterval(120))
        _ = try write("Usun Browser-2026-12-21-090000.ips", ips, at: start.addingTimeInterval(60))
        _ = try write("Usun Browser Helper (Renderer)-2026-12-21-110000.ips", ips, at: start.addingTimeInterval(300))
        _ = try write("watchman-2026-12-21-110000.ips", ips, at: start.addingTimeInterval(300))

        XCTAssertEqual(AppCrashFile.newest(in: folder, appName: "Usun Browser", after: start)?.lastPathComponent,
                       newest.lastPathComponent)
        XCTAssertNil(AppCrashFile.newest(in: folder, appName: "Usun Browser", after: start.addingTimeInterval(600)))
    }

    // MARK: The log

    func testLogAppendsAndKeepsTheLastLines() throws {
        let log = CrashLog(url: folder.appendingPathComponent("crashes.log"), keepLines: 3)
        for code in 1...5 {
            try log.append(report(.page(host: "h\(code).com", status: .crashed, code: Int32(code))))
        }
        let lines = try String(contentsOf: log.url, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[0].contains("h3.com"))
        XCTAssertTrue(lines[2].contains("h5.com"))
    }

    // MARK: The run marker

    func testRunMarkerTellsAnUncleanEnd() throws {
        let marker = RunMarker(url: folder.appendingPathComponent("running"))
        XCTAssertNil(marker.begin(now: date))  // first run
        marker.end()
        XCTAssertNil(marker.begin(now: date.addingTimeInterval(10)))  // last run ended cleanly
        // Not ended: the next start learns when the unclean run began.
        let next = try XCTUnwrap(marker.begin(now: date.addingTimeInterval(20)))
        XCTAssertEqual(next.timeIntervalSince1970, date.addingTimeInterval(10).timeIntervalSince1970, accuracy: 1)
    }
}
