import XCTest
@testable import UsunCore

final class ExtensionCatalogTests: XCTestCase {
    private var profile: URL!

    override func setUpWithError() throws {
        profile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: profile) }

    private func write(_ path: String, _ text: String) throws {
        let file = profile.appendingPathComponent("Extensions/" + path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func id(_ letter: Character) -> String { String(repeating: letter, count: 32) }

    func testReadsInstalledExtensions() throws {
        try write("a/1_0/manifest.json", """
            {"name":"__MSG_appName__","version":"1.2","default_locale":"en","icons":{"16":"i16.png","128":"i128.png"},
             "action":{"default_popup":"/ui/popup.html"},"options_ui":{"page":"options.html"}}
            """)
        try write("a/1_0/_locales/en/messages.json", #"{"appname":{"message":"Zed"}}"#)
        try write("a/1_0/i128.png", "x")
        try write("b/1/manifest.json", #"{"name":"Alpha","version":"3","icons":{"48":"../../secret.png"}}"#)
        try write("secret.png", "x")
        try write("c/1/manifest.json", #"{"name":"A theme","version":"1","theme":{}}"#)
        let settings = """
            {"\(id("a"))":{"path":"a/1_0","location":1,"disable_reasons":[],"from_webstore":true},
             "\(id("b"))":{"path":"b/1","location":4,"disable_reasons":[1]},
             "\(id("c"))":{"path":"c/1","location":1},
             "\(id("d"))":{"path":"gone/1","location":1},
             "\(id("e"))":{"path":"b/1","location":5},
             "../../evil":{"path":"b/1","location":1}}
            """
        let found = ExtensionCatalog.extensions(settings: Data(settings.utf8), profile: profile)
        XCTAssertEqual(found.map(\.name), ["Alpha", "Zed"])
        XCTAssertFalse(found[0].isEnabled)
        XCTAssertNil(found[0].icon, "an icon outside the extension's folder")
        XCTAssertNil(found[0].popupURL)
        XCTAssertTrue(found[1].isEnabled && found[1].isFromStore)
        XCTAssertEqual(found[1].icon?.lastPathComponent, "i128.png")
        XCTAssertEqual(found[1].popupURL, "chrome-extension://\(id("a"))/ui/popup.html")
        XCTAssertEqual(found[1].optionsURL, "chrome-extension://\(id("a"))/options.html")
        XCTAssertEqual(InstalledExtension.id(of: found[1].popupURL!), id("a"))
    }

    func testNothingInstalled() {
        XCTAssertEqual(ExtensionCatalog.extensions(settings: Data("null".utf8), profile: profile), [])
    }
}
