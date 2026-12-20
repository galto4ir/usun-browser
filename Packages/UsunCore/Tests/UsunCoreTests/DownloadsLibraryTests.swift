import XCTest
@testable import UsunCore

final class DownloadsLibraryTests: XCTestCase {
    let folder = URL(fileURLWithPath: "/tmp/dl")

    func testUniqueURLKeepsFreeName() {
        let url = DownloadsLibrary.uniqueURL(in: folder, suggestedName: "a.zip") { _ in false }
        XCTAssertEqual(url.lastPathComponent, "a.zip")
    }

    func testUniqueURLNumbersTakenNames() {
        let taken: Set<String> = ["photos.zip", "photos (1).zip"]
        let url = DownloadsLibrary.uniqueURL(in: folder, suggestedName: "photos.zip") { taken.contains($0.lastPathComponent) }
        XCTAssertEqual(url.lastPathComponent, "photos (2).zip")
    }

    func testUniqueURLWithoutExtension() {
        let url = DownloadsLibrary.uniqueURL(in: folder, suggestedName: "README") { $0.lastPathComponent == "README" }
        XCTAssertEqual(url.lastPathComponent, "README (1)")
    }

    func testUniqueURLDoubleExtensionNumbersBeforeLastDot() {
        let url = DownloadsLibrary.uniqueURL(in: folder, suggestedName: "a.tar.gz") { $0.lastPathComponent == "a.tar.gz" }
        XCTAssertEqual(url.lastPathComponent, "a.tar (1).gz")
    }

    func testSanitizedNameStaysInFolder() {
        let url = DownloadsLibrary.uniqueURL(in: folder, suggestedName: "../.secret/x:y") { _ in false }
        XCTAssertEqual(url.deletingLastPathComponent().path, folder.path)
        XCTAssertFalse(url.lastPathComponent.hasPrefix("."))
        XCTAssertFalse(url.lastPathComponent.contains("/"))
        XCTAssertEqual(DownloadsLibrary.uniqueURL(in: folder, suggestedName: "  ") { _ in false }.lastPathComponent, "download")
    }

    func testKinds() {
        XCTAssertTrue(DownloadsLibrary.matches("a.PNG", kind: .images))
        XCTAssertTrue(DownloadsLibrary.matches("a.mov", kind: .videos))
        XCTAssertTrue(DownloadsLibrary.matches("a.zip", kind: .archives))
        XCTAssertTrue(DownloadsLibrary.matches("a.pdf", kind: .documents))
        XCTAssertFalse(DownloadsLibrary.matches("a.pdf", kind: .images))
        XCTAssertTrue(DownloadsLibrary.isMedia("clip.webm"))
        XCTAssertFalse(DownloadsLibrary.isMedia("notes.txt"))
    }

    func file(_ name: String, _ date: Date, folder isFolder: Bool = false) -> DownloadsLibrary.File {
        .init(url: folder.appendingPathComponent(name), date: date, isFolder: isFolder, source: nil)
    }

    func testFilterSortsNewestFirstAndSearches() {
        let now = Date()
        let files = [file("old.zip", now - 100), file("New Photo.png", now), file("dir", now - 50, folder: true)]
        XCTAssertEqual(DownloadsLibrary.filter(files, kind: .all, query: "").map(\.name), ["New Photo.png", "dir", "old.zip"])
        XCTAssertEqual(DownloadsLibrary.filter(files, kind: .all, query: "photo").map(\.name), ["New Photo.png"])
        XCTAssertEqual(DownloadsLibrary.filter(files, kind: .archives, query: "").map(\.name), ["old.zip"])
    }

    func testSections() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 12))!
        let day: TimeInterval = 86_400
        let files = [file("a", now), file("b", now - day), file("c", now - 2 * day), file("d", now - 2 * day - 60),
                     file("e", now - 40 * day)]
        let sections = DownloadsLibrary.sections(files, now: now, calendar: calendar)
        XCTAssertEqual(sections.map(\.title), ["Today", "Yesterday", "2 days ago", "November 2026"])
        XCTAssertEqual(sections[2].files.map(\.name), ["c", "d"])
    }

    func testSubtitle() {
        XCTAssertEqual(DownloadsLibrary.subtitle(kind: "ZIP archive", source: URL(string: "https://www.example.com/a.zip")),
                       "ZIP archive from example.com")
        XCTAssertEqual(DownloadsLibrary.subtitle(kind: "PDF document", source: nil), "PDF document")
    }

    func testProgressText() {
        XCTAssertEqual(DownloadsLibrary.progressText(received: 18_300_000, total: 43_600_000, speed: 2_100_000, paused: false),
                       "41% · 18.3 of 43.6 MB · 2.1 MB/s")
        XCTAssertEqual(DownloadsLibrary.progressText(received: 18_300_000, total: 0, speed: 0, paused: false), "18.3 MB")
        XCTAssertEqual(DownloadsLibrary.progressText(received: 500, total: 1000, speed: 10, paused: true), "Paused · 50% · 0.5 of 1 KB")
        XCTAssertEqual(DownloadsLibrary.size(820_000), "820 KB")
        XCTAssertEqual(DownloadsLibrary.size(1_234_000_000), "1.2 GB")
    }
}
