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
