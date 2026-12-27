import ServiceManagement
import XCTest
@testable import CahVeil

/// F-10.1 / F-10.2: when CahVeil adds itself to the login items, and what Settings says.
final class LoginItemTests: XCTestCase {
    private func registers(installed: Bool = true, wanted: Bool = true, _ status: SMAppService.Status,
                           last: String? = nil) -> Bool {
        LoginItem.shouldRegister(isInstalled: installed, isWanted: wanted, status: status,
                                 registeredBuild: last, build: "0.1.1 (2)")
    }

    func testFirstLaunchRegisters() {
        XCTAssertTrue(registers(.notRegistered))
        XCTAssertTrue(registers(.notFound))
    }

    func testRemovedInSystemSettingsIsNotAddedBack() {
        XCTAssertFalse(registers(.notRegistered, last: "0.1.1 (2)"))
        XCTAssertFalse(registers(.requiresApproval))
        XCTAssertFalse(registers(.requiresApproval, last: "0.1.0 (1)"), "switched off stays off after an update")
    }

    func testUpdateThatLostTheRegistrationRegistersAgain() {
        XCTAssertTrue(registers(.notFound, last: "0.1.0 (1)"))
    }

    func testTurnedOffOrNotInstalledNeverRegisters() {
        XCTAssertFalse(registers(wanted: false, .notRegistered))
        XCTAssertFalse(registers(installed: false, .notRegistered))
        XCTAssertFalse(registers(.enabled))
    }

    func testStateShownInSettings() {
        XCTAssertEqual(LoginItem.state(isInstalled: true, isWanted: true, status: .enabled), .on)
        XCTAssertEqual(LoginItem.state(isInstalled: true, isWanted: true, status: .requiresApproval), .blockedInSystemSettings)
        XCTAssertEqual(LoginItem.state(isInstalled: true, isWanted: true, status: .notRegistered), .blockedInSystemSettings)
        XCTAssertEqual(LoginItem.state(isInstalled: true, isWanted: false, status: .notRegistered), .off)
        // Turning it off failed: it is still on, and Settings must say so.
        XCTAssertEqual(LoginItem.state(isInstalled: true, isWanted: false, status: .enabled), .on)
        XCTAssertEqual(LoginItem.state(isInstalled: false, isWanted: true, status: .notFound), .notInstalled)
    }

    func testOnlyCopiesInAnApplicationsFolderCount() {
        let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
        XCTAssertTrue(SelfInstaller.isInApplications(bundlePath: "/Applications/CahVeil.app", homeDirectory: home))
        XCTAssertTrue(SelfInstaller.isInApplications(bundlePath: "/Users/tester/Applications/CahVeil.app", homeDirectory: home))
        XCTAssertFalse(SelfInstaller.isInApplications(bundlePath: "/Volumes/Storage/Dev/build/Release/CahVeil.app", homeDirectory: home))
        // macOS runs a quarantined copy from a temporary path; never register that one.
        XCTAssertFalse(SelfInstaller.isInApplications(
            bundlePath: "/private/var/folders/ab/cd/T/AppTranslocation/1234/d/CahVeil.app", homeDirectory: home))
        XCTAssertFalse(SelfInstaller.isInApplications(bundlePath: "/Users/other/Applications/CahVeil.app", homeDirectory: home))
    }
}
