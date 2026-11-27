import XCTest
@testable import UsunCore

final class ImportFilesTests: XCTestCase {
    private var folder: URL!
    private let now = ImportFixtures.now
    private let key = ChromiumCookieCrypto.key(fromSafeStoragePassword: ImportFixtures.safeStoragePassword)

    override func setUpWithError() throws {
        folder = try ImportFixtures.makeTemporaryFolder()
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func file(_ name: String) -> URL {
        folder.appendingPathComponent(name)
    }

    private func isRegularFile(_ url: URL) throws -> Bool {
        try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeRegular
    }

    // MARK: withCopy

    func testWithCopyCopiesTheSidecarFilesAndDeletesTheCopy() throws {
        for (name, text) in [("Data", "main"), ("Data-wal", "wal"), ("Data-journal", "journal")] {
            try Data(text.utf8).write(to: file(name))
        }
        var copy: URL?
        let result = try ImportFiles.withCopy(of: file("Data")) { url -> String in
            copy = url
            XCTAssertNotEqual(url.deletingLastPathComponent().path, folder.path)
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "main")
            XCTAssertEqual(try String(contentsOf: URL(fileURLWithPath: url.path + "-wal"), encoding: .utf8), "wal")
            XCTAssertEqual(try String(contentsOf: URL(fileURLWithPath: url.path + "-journal"), encoding: .utf8), "journal")
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path + "-shm"))
            return "done"
        }
        XCTAssertEqual(result, "done")
        let copied = try XCTUnwrap(copy)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copied.deletingLastPathComponent().path), "the copy is deleted")

        // Deleted after a failure too.
        struct Failure: Error {}
        XCTAssertThrowsError(try ImportFiles.withCopy(of: file("Data")) { url in
            copy = url
            throw Failure()
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(copy).deletingLastPathComponent().path))
    }

    func testAMissingFileOrADirectoryThrows() throws {
        XCTAssertThrowsError(try ImportFiles.withCopy(of: file("Nothing")) { _ in XCTFail("nothing to read") })
        try FileManager.default.createDirectory(at: file("Folder"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try ImportFiles.withCopy(of: file("Folder")) { _ in XCTFail("a folder is not read") }) { error in
            XCTAssertEqual(error as? ImportFiles.Error, .notARegularFile)
        }
        // A link to a folder, and a link to nothing.
        try FileManager.default.createSymbolicLink(at: file("FolderLink"), withDestinationURL: file("Folder"))
        XCTAssertThrowsError(try ImportFiles.withCopy(of: file("FolderLink")) { _ in XCTFail("a folder is not read") })
        try FileManager.default.createSymbolicLink(at: file("Dangling"), withDestinationURL: file("Nothing"))
        XCTAssertThrowsError(try ImportFiles.withCopy(of: file("Dangling")) { _ in XCTFail("nothing to read") })
    }

    func testASymlinkIsReadThroughARealCopy() throws {
        try Data("main".utf8).write(to: file("Real"))
        try Data("wal".utf8).write(to: file("Real-wal"))
        try FileManager.default.createSymbolicLink(at: file("Data"), withDestinationURL: file("Real"))
        try ImportFiles.withCopy(of: file("Data")) { copy in
            XCTAssertEqual(copy.lastPathComponent, "Data")
            XCTAssertTrue(try isRegularFile(copy), "the copy is the file itself, not a link to the source")
            XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "main")
            // The real file's sidecar comes along, under the copy's name.
            XCTAssertTrue(try isRegularFile(URL(fileURLWithPath: copy.path + "-wal")))
            // Writing to the copy can't reach the source.
            try Data("changed".utf8).write(to: copy, options: [])
        }
        XCTAssertEqual(try String(contentsOf: file("Real"), encoding: .utf8), "main")
    }

    // MARK: Databases behind symlinks

    func testASymlinkedHistoryIsReadFromACopyAndLeftUnchanged() throws {
        let real = file("elsewhere")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        // The "browser" still has the file open: its rows are only in the -wal file.
        let browser = try ImportFixtures.makeHistory(at: real.appendingPathComponent("History"), wal: true)
        let profile = file("Profile")
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: profile.appendingPathComponent("History"), withDestinationURL: real.appendingPathComponent("History")
        )
        let before = (
            try Data(contentsOf: real.appendingPathComponent("History")),
            try Data(contentsOf: real.appendingPathComponent("History-wal"))
        )

        let visits = try ChromiumData.history(profileFolder: profile, now: now)
        XCTAssertEqual(visits.map(\.url), ["https://usun.dev/", "file:///tmp/a.html"])

        XCTAssertEqual(try Data(contentsOf: real.appendingPathComponent("History")), before.0)
        XCTAssertEqual(try Data(contentsOf: real.appendingPathComponent("History-wal")), before.1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: real.path).sorted(),
                       ["History", "History-shm", "History-wal"], "no new file next to the source")
        XCTAssertEqual(try browser.query("SELECT count(*) AS n FROM urls").first?.integer("n"), 5)
    }

    func testASymlinkedCookiesFileIsReadFromACopyAndLeftUnchanged() throws {
        try ImportFixtures.makeCookies(at: file("RealCookies"), version: 24, key: key)
        let before = try Data(contentsOf: file("RealCookies"))
        let profile = file("Profile")
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: profile.appendingPathComponent("Cookies"), withDestinationURL: file("RealCookies")
        )
        let result = try ChromiumData.cookies(profileFolder: profile, key: key, now: now)
        XCTAssertEqual(result.cookies.map(\.name), ["p", "sid", "s"])
        XCTAssertEqual(try Data(contentsOf: file("RealCookies")), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["Profile", "RealCookies"])
    }
}

extension ImportFilesTests {
    // MARK: Stale copies

    func testRemoveStaleCopiesDeletesOnlyImportFolders() throws {
        let files = FileManager.default
        let stale = folder.appendingPathComponent("usun-import-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: stale, withIntermediateDirectories: true)
        try Data("copy".utf8).write(to: stale.appendingPathComponent("Cookies"))
        let other = folder.appendingPathComponent("someone-else", isDirectory: true)
        try files.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: folder.appendingPathComponent("usun-import-notes.txt"))

        ImportFiles.removeStaleCopies(in: folder)

        XCTAssertEqual(try files.contentsOfDirectory(atPath: folder.path).sorted(), ["someone-else", "usun-import-notes.txt"])
        // A temporary folder that doesn't exist is fine.
        ImportFiles.removeStaleCopies(in: folder.appendingPathComponent("missing"))
    }
}
