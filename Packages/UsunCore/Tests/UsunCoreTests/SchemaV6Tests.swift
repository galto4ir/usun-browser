import XCTest
@testable import UsunCore

/// Schema v6: each profile's glass.
final class SchemaV6Tests: XCTestCase {
    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testGlassIsSavedAndReadBack() throws {
        let url = try tempDir().appendingPathComponent("app.sqlite")
        let store = try BrowserStore(database: Database(path: url.path))
        var record = ProfileRecord(id: "work", name: "Work", icon: "🛠", color: "#00c2ff", position: 1, glass: 0.7)
        try store.insertProfile(record)
        XCTAssertEqual(try store.profiles().first { $0.id == "work" }?.glass, 0.7)
        record.glass = 0.2
        try store.updateProfile(record)
        XCTAssertEqual(try store.profiles().first { $0.id == "work" }?.glass, 0.2)
    }

    func testAVersion5DatabaseKeepsItsLook() throws {
        let url = try tempDir().appendingPathComponent("app.sqlite")
        do {
            let store = try BrowserStore(database: Database(path: url.path))
            try store.insertProfile(ProfileRecord(id: "work", name: "Work", icon: "🛠", color: "#00c2ff", position: 1))
            try store.database.execute("ALTER TABLE profiles DROP COLUMN glass")
            try store.database.setUserVersion(5)
        }
        let store = try BrowserStore(database: Database(path: url.path))
        XCTAssertEqual(try store.database.userVersion(), BrowserStore.schemaVersion)
        XCTAssertEqual(try store.profiles().first { $0.id == "work" }?.glass, ProfileTheme.standardGlass)
    }

    func testGlassSetsHowOpaqueTheBackgroundIs() {
        XCTAssertEqual(ProfileTheme.backgroundOpacity(glass: 0), 1)
        XCTAssertEqual(ProfileTheme.backgroundOpacity(glass: 1), 0.25)
        XCTAssertEqual(ProfileTheme.backgroundOpacity(glass: ProfileTheme.standardGlass), 0.88, accuracy: 0.001)
        let theme = ProfileTheme(appearance: .dark, intensity: 0.5, grain: 0.3, glass: 0.6)
        XCTAssertEqual(theme.palette(color: "#00c2ff").backgroundOpacity, 0.55, accuracy: 0.001)
    }
}
