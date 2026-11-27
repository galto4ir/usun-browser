import XCTest
@testable import UsunCore

final class AppPathsTests: XCTestCase {
    func testStandardRootIsInApplicationSupport() {
        let paths = AppPaths.standard(environment: [:])
        XCTAssertTrue(
            paths.root.path.hasSuffix("/Library/Application Support/Usun Browser"),
            paths.root.path
        )
    }

    func testDataRootCanBeOverriddenForTests() {
        let paths = AppPaths.standard(environment: ["USUN_DATA_ROOT": "/tmp/usun-test-root"])
        XCTAssertEqual(paths.root.path, "/tmp/usun-test-root")
    }

    func testEmptyOverrideIsIgnored() {
        let paths = AppPaths.standard(environment: ["USUN_DATA_ROOT": ""])
        XCTAssertTrue(paths.root.path.hasSuffix("/Usun Browser"))
    }

    func testChildPathsLiveInsideRoot() {
        let paths = AppPaths(root: URL(fileURLWithPath: "/r", isDirectory: true))
        XCTAssertEqual(paths.profilesDirectory.path, "/r/Profiles")
        XCTAssertEqual(paths.profileDirectory(id: "personal").path, "/r/Profiles/personal")
        XCTAssertEqual(paths.database.path, "/r/app.sqlite")
        XCTAssertEqual(paths.cefLog.path, "/r/cef.log")
    }

    func testCEFRootIsTheProfilesFolder() {
        let paths = AppPaths(root: URL(fileURLWithPath: "/r", isDirectory: true))
        XCTAssertEqual(paths.cefRootCachePath.path, "/r/Profiles")
        // CEF only persists a profile whose folder is a direct child of its root.
        XCTAssertEqual(
            paths.profileDirectory(id: "personal").deletingLastPathComponent().path,
            paths.cefRootCachePath.path
        )
    }

    func testProfileIDValidation() {
        for ok in ["personal", "work", "A1_b-2", "profiles", "profile_x", "defaults", UUID().uuidString, String(repeating: "a", count: 64)] {
            XCTAssertTrue(AppPaths.isValidProfileID(ok), ok)
        }
        for bad in ["", "../x", "a/b", ".", "a b", "münchen", String(repeating: "a", count: 65)] {
            XCTAssertFalse(AppPaths.isValidProfileID(bad), bad)
        }
    }

    func testChromiumFolderNamesAreReserved() {
        let reserved = [
            "default", "Default", "DEFAULT", "guest", "System",
            "Profile1", "profile-2", "PROFILE-10",
            "Dictionaries", "Variations", "BrowserMetrics", "Crashpad",
            "ShaderCache", "GrShaderCache", "GraphiteDawnCache", "SODA",
            "component_crx_cache", "extensions_crx_cache", "segmentation_platform",
            "optimization_guide_model_store", "hyphen-data", "OnDeviceHeadSuggestModel",
            "CertificateRevocation", "ChromeFeatureState", "GPUPersistentCache",
            "NativeMessagingHosts", "OptGuidePredictionModels", "OptimizationGuideModelsManifest",
            // Contain spaces, so already rejected by the character rule.
            "System Profile", "Guest Profile", "Profile 1", "Safe Browsing",
        ]
        for id in reserved {
            XCTAssertFalse(AppPaths.isValidProfileID(id), id)
        }
    }

    func testOnlyFoldersOfDeletedProfilesAreRemoved() {
        let names = ["Default", "Local State", "personal", "p-1234abcd", "p-deadbeef", "p-0000gone", "Crashpad"]
        XCTAssertEqual(
            AppPaths.profileFoldersToRemove(
                pendingDeletions: ["p-deadbeef"], existingIDs: ["personal"], folderNames: names
            ),
            ["p-deadbeef"],
            "p-1234abcd has no profile row (e.g. the database was reset) but was never deleted: it stays"
        )
    }

    func testFoldersWithoutARowAreKeptWhenNothingWasDeleted() {
        // After BrowserStore.open resets a damaged database only "personal" exists:
        // the other profiles' folders (logins, cookies) must survive.
        XCTAssertEqual(
            AppPaths.profileFoldersToRemove(
                pendingDeletions: [], existingIDs: ["personal"], folderNames: ["personal", "p-1234abcd", "p-deadbeef"]
            ),
            []
        )
    }

    func testFoldersOfExistingProfilesAreNeverRemoved() {
        XCTAssertEqual(
            AppPaths.profileFoldersToRemove(
                pendingDeletions: ["personal", "p-deadbeef"], existingIDs: ["personal", "p-deadbeef"],
                folderNames: ["personal", "p-deadbeef"]
            ),
            []
        )
    }

    func testOnlyValidProfileFoldersAreRemoved() {
        XCTAssertEqual(
            AppPaths.profileFoldersToRemove(
                pendingDeletions: ["Default", "..", "p-../x", "Profile 1", "p-deadbeef"], existingIDs: [],
                folderNames: ["Default", "..", "p-../x", "Profile 1", "p-deadbeef"]
            ),
            ["p-deadbeef"]
        )
    }
}
