import XCTest
@testable import UsunCore

final class ImportSourceTests: XCTestCase {
    private let support = URL(fileURLWithPath: "/s", isDirectory: true)

    func testFoldersKeychainNamesAndBundleIDs() {
        XCTAssertEqual(ImportSource.allCases, [.arc, .chrome, .brave, .edge])
        XCTAssertEqual(ImportSource.allCases.map { $0.dataFolder(in: support).path }, [
            "/s/Arc/User Data", "/s/Google/Chrome", "/s/BraveSoftware/Brave-Browser", "/s/Microsoft Edge",
        ])
        XCTAssertEqual(ImportSource.allCases.map(\.keychainService), [
            "Arc Safe Storage", "Chrome Safe Storage", "Brave Safe Storage", "Microsoft Edge Safe Storage",
        ])
        XCTAssertEqual(ImportSource.allCases.map(\.keychainAccount), ["Arc", "Chrome", "Brave", "Microsoft Edge"])
        XCTAssertEqual(ImportSource.allCases.map(\.bundleIdentifier), [
            "company.thebrowser.Browser", "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac",
        ])
        XCTAssertEqual(ImportSource.allCases.map(\.displayName), ["Arc", "Chrome", "Brave", "Microsoft Edge"])
    }

    func testOnlyArcHasASidebarFile() {
        XCTAssertEqual(ImportSource.arc.arcSidebarFile(in: support)?.path, "/s/Arc/StorableSidebar.json")
        XCTAssertNil(ImportSource.chrome.arcSidebarFile(in: support))
        XCTAssertNil(ImportSource.brave.arcSidebarFile(in: support))
        XCTAssertNil(ImportSource.edge.arcSidebarFile(in: support))
    }

    func testOnlyArcHasAnIconCache() {
        XCTAssertEqual(ImportSource.arc.arcIconCacheFolder(in: support)?.path, "/s/Arc/SidebarItemsFaviconCache")
        XCTAssertNil(ImportSource.chrome.arcIconCacheFolder(in: support))
        XCTAssertNil(ImportSource.brave.arcIconCacheFolder(in: support))
        XCTAssertNil(ImportSource.edge.arcIconCacheFolder(in: support))
    }

    func testASourceIsAvailableWhenItsFolderHasLocalState() throws {
        let folder = try ImportFixtures.makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertEqual(ImportSource.available(in: folder), [])

        for source in [ImportSource.arc, .brave] {
            let data = source.dataFolder(in: folder)
            try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: data.appendingPathComponent("Local State"))
        }
        // A data folder without Local State doesn't count.
        try FileManager.default.createDirectory(at: ImportSource.chrome.dataFolder(in: folder), withIntermediateDirectories: true)
        XCTAssertEqual(ImportSource.available(in: folder), [.arc, .brave])
    }
}
