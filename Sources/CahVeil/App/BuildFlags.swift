import Foundation

/// Development-only switches, in one place so the 0.1 release gate ("no Release build
/// contains DEBUG skip paths", TEST-PLAN §7) has one thing to check.
/// `scripts/check-release-build.sh` builds Release and fails if any of these names
/// survive in the binary.
enum BuildFlags {
    #if DEBUG
    /// Unit tests are hosted in the app. Protection must not start there: it would act
    /// on the developer's real apps and settings.
    static var isHostingUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
    /// The smoke test protects TextEdit through a launch argument
    /// (`-cahveil.protectedApplications`), so real settings are never touched.
    static let allowsLaunchOverrides = true
    /// The smoke test is the only thing that passes the protected apps as a launch argument.
    static var isSmokeTest: Bool {
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["cahveil.protectedApplications"] != nil
    }
    #else
    static let isHostingUnitTests = false
    /// In Release a launch argument cannot replace the saved protected-app list or set a pause.
    static let allowsLaunchOverrides = false
    static let isSmokeTest = false
    #endif
}
