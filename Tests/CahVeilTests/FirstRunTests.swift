import XCTest
@testable import CahVeil

/// B-24 / F-06.4: CahVeil installs itself when opened from its disk image, and
/// says where it lives on first launch.
final class FirstRunTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)

    func testOpenedFromDiskImageInstallsToApplications() {
        let plan = SelfInstaller.plan(bundlePath: "/Volumes/CahVeil 0.1.0/CahVeil.app", volumeIsReadOnly: true,
                                      systemApplicationsWritable: true, homeDirectory: home)
        XCTAssertEqual(plan, .install(destinationFolder: URL(fileURLWithPath: "/Applications", isDirectory: true)))
    }

    func testStandardUserInstallsToHomeApplications() {
        let plan = SelfInstaller.plan(bundlePath: "/Volumes/CahVeil 0.1.0/CahVeil.app", volumeIsReadOnly: true,
                                      systemApplicationsWritable: false, homeDirectory: home)
        XCTAssertEqual(plan, .install(destinationFolder: home.appendingPathComponent("Applications", isDirectory: true)))
    }

    func testTranslocatedCopyInstalls() {
        let path = "/private/var/folders/ab/cd/T/AppTranslocation/1234/d/CahVeil.app"
        let plan = SelfInstaller.plan(bundlePath: path, volumeIsReadOnly: false, systemApplicationsWritable: true, homeDirectory: home)
        XCTAssertNotEqual(plan, .none)
    }

    func testInstalledOrDevelopmentCopiesDoNothing() {
        for (path, readOnly) in [("/Applications/CahVeil.app", false),
                                 ("/Users/tester/Applications/CahVeil.app", false),
                                 ("/Volumes/Storage/Dev/build/Release/CahVeil.app", false)] {
            XCTAssertEqual(SelfInstaller.plan(bundlePath: path, volumeIsReadOnly: readOnly,
                                              systemApplicationsWritable: true, homeDirectory: home), .none, path)
        }
    }

    // MARK: Installing from a downloaded (quarantined) disk image

    private func makeApp(_ name: String, in folder: URL, contents: String) throws -> URL {
        let app = folder.appendingPathComponent(name, isDirectory: true)
        let binary = app.appendingPathComponent("Contents/MacOS/CahVeil")
        try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: binary)
        let flag = "0083;00000000;Safari;"
        for item in [app, binary] {
            XCTAssertEqual(setxattr(item.path, "com.apple.quarantine", flag, flag.utf8.count, 0, 0), 0)
        }
        return app
    }

    private func isQuarantined(_ item: URL) -> Bool { getxattr(item.path, "com.apple.quarantine", nil, 0, 0, 0) >= 0 }
    private func contents(_ app: URL) -> String? { try? String(contentsOf: app.appendingPathComponent("Contents/MacOS/CahVeil"), encoding: .utf8) }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cahveil-install-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testInstalledCopyHasNoQuarantineFlag() throws {
        let root = try temporaryFolder()
        let source = try makeApp("CahVeil.app", in: root.appendingPathComponent("dmg"), contents: "new")
        let installed = root.appendingPathComponent("Applications/CahVeil.app")
        try SelfInstaller.install(source, to: installed) { _ in XCTFail("nothing to replace"); return nil }
        XCTAssertEqual(contents(installed), "new")
        XCTAssertTrue(isQuarantined(source))
        for item in ["", "Contents", "Contents/MacOS", "Contents/MacOS/CahVeil"] {
            XCTAssertFalse(isQuarantined(installed.appendingPathComponent(item)), item)
        }
    }

    /// The bug in 0.1.1: a translocated app is a view of the installed copy, so moving that
    /// copy to the Bin first left nothing to copy from.
    func testNewCopyIsCompleteBeforeTheOldOneMoves() throws {
        let root = try temporaryFolder()
        let installed = try makeApp("CahVeil.app", in: root.appendingPathComponent("Applications"), contents: "same app")
        let bin = root.appendingPathComponent("old.app")
        try SelfInstaller.install(installed, to: installed) { try FileManager.default.moveItem(at: $0, to: bin); return bin }
        XCTAssertEqual(contents(installed), "same app")
        XCTAssertFalse(isQuarantined(installed))
        XCTAssertEqual(contents(bin), "same app")
    }

    func testFailedInstallKeepsTheOldCopy() throws {
        let root = try temporaryFolder()
        let installed = try makeApp("CahVeil.app", in: root.appendingPathComponent("Applications"), contents: "old")
        let missing = root.appendingPathComponent("gone/CahVeil.app")
        XCTAssertThrowsError(try SelfInstaller.install(missing, to: installed) { _ in XCTFail("moved too early"); return nil })
        XCTAssertEqual(contents(installed), "old")

        let source = try makeApp("CahVeil.app", in: root.appendingPathComponent("dmg"), contents: "new")
        XCTAssertThrowsError(try SelfInstaller.install(source, to: installed) { _ in throw CocoaError(.fileWriteNoPermission) })
        XCTAssertEqual(contents(installed), "old")
    }

    func testWelcomeShowsOnceAndNotToExistingUsers() {
        XCTAssertTrue(WelcomeWindowController.shouldShow(alreadyShown: false, protectedAppCount: 0))
        XCTAssertFalse(WelcomeWindowController.shouldShow(alreadyShown: true, protectedAppCount: 0))
        XCTAssertFalse(WelcomeWindowController.shouldShow(alreadyShown: false, protectedAppCount: 2))
    }

    func testResetScriptResetsPermissionsThenReopens() {
        let script = SettingsReset.afterQuitScript(appPath: "/Users/tester/Applications/Cah'Veil.app")
        XCTAssertTrue(script.hasPrefix("sleep 1; "))
        XCTAssertTrue(script.contains("tccutil reset All com.cahveil.app"))
        XCTAssertTrue(script.hasSuffix("/usr/bin/open '/Users/tester/Applications/Cah'\\''Veil.app'"))
        XCTAssertEqual(SettingsReset.defaultsDomains, ["com.cahveil.app", "com.cahvaultlock.app"])
    }
}
