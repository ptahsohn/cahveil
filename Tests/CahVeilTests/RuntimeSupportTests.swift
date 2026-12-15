import XCTest
@testable import CahVeil

final class RuntimeSupportTests: XCTestCase {
    // T-EVT-01 (0.1 sink): only allow-listed detail keys are recorded.
    func testEventDetailsAreFilteredToAllowList() {
        let filtered = SecurityEventLog.filteredDetails(["reason": "idle", "windowTitle": "Secret chat", "typed": "hunter2"])
        XCTAssertEqual(filtered, ["reason": "idle"])
    }

    // F-04.3/F-04.4: one persisted mode; timed pauses survive relaunch, "until login" does not.
    @MainActor
    func testProtectionModePersistence() {
        let defaults = UserDefaults(suiteName: "cahveil.tests.\(UUID().uuidString)")!
        let store = ProtectionStore(defaults: defaults)
        let now = Date()
        XCTAssertEqual(store.loadMode(now: now), .active)

        store.saveMode(.paused(until: now.addingTimeInterval(600)))
        XCTAssertEqual(store.loadMode(now: now), .paused(until: now.addingTimeInterval(600)))
        XCTAssertEqual(store.loadMode(now: now.addingTimeInterval(601)), .active)

        store.saveMode(.paused(until: nil))
        XCTAssertEqual(store.loadMode(now: now), .active)
    }

    func testNonLockableListCoversRecoveryTools() {
        for id in ["com.apple.finder", "com.apple.Terminal", "com.apple.ActivityMonitor", "com.apple.systempreferences", "com.cahveil.app"] {
            XCTAssertTrue(NonLockableApps.contains(id), id)
        }
    }

    @MainActor
    func testSettingsMigrateFromCahVaultLock() {
        let legacy = UserDefaults(suiteName: "cahveil.tests.legacy.\(UUID().uuidString)")!
        let current = UserDefaults(suiteName: "cahveil.tests.current.\(UUID().uuidString)")!
        let json = #"[{"bundleIdentifier":"net.whatsapp.WhatsApp","displayName":"WhatsApp","isEnabled":true,"privacyMode":"balanced","relockOnSwitch":true,"excludedWindowIdentifiers":[]}]"#
        legacy.set(Data(json.utf8), forKey: "cahvaultlock.protectedApplications")
        ProtectionStore.migrateFromCahVaultLock(into: current, key: "cahveil.protectedApplications", legacy: legacy)
        let store = ProtectionStore(defaults: current)
        XCTAssertEqual(store.applications.map(\.bundleIdentifier), ["net.whatsapp.WhatsApp"])
        // Never overwrites existing CahVeil settings.
        legacy.set(Data("[]".utf8), forKey: "cahvaultlock.protectedApplications")
        ProtectionStore.migrateFromCahVaultLock(into: current, key: "cahveil.protectedApplications", legacy: legacy)
        XCTAssertEqual(ProtectionStore(defaults: current).applications.count, 1)
    }

    @MainActor
    func testLoadingSettingsDoesNotWriteThemBack() {
        let defaults = UserDefaults(suiteName: "cahveil.tests.load.\(UUID().uuidString)")!
        defaults.set(Data(#"[{"bundleIdentifier":"com.apple.TextEdit","displayName":"TextEdit"}]"#.utf8), forKey: "cahveil.protectedApplications")
        var writes = 0
        let token = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: nil) { _ in writes += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        let store = ProtectionStore(defaults: defaults)
        XCTAssertEqual(store.applications.count, 1)
        XCTAssertEqual(writes, 0, "loading settings wrote them back")
    }

    // 0.1 gate (TEST-PLAN §7): in Release a launch argument cannot replace the saved
    // protected-app list or set a pause. Debug keeps the override for the smoke test.
    @MainActor
    func testReleaseIgnoresLaunchArgumentOverrides() {
        let suite = "cahveil.tests.override.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let saved = Data(#"[{"bundleIdentifier":"net.whatsapp.WhatsApp","displayName":"WhatsApp"}]"#.utf8)
        defaults.set(saved, forKey: "cahveil.protectedApplications")
        let injected: [String: Any] = [
            "cahveil.protectedApplications": Data("[]".utf8),
            "cahveil.pausedUntil": Date().addingTimeInterval(3600),
        ]
        let release = ProtectionStore(defaults: defaults, domainName: suite,
                                      allowsLaunchOverrides: false, launchArguments: injected)
        XCTAssertEqual(release.applications.map(\.bundleIdentifier), ["net.whatsapp.WhatsApp"])
        XCTAssertEqual(release.loadMode(), .active)
    }

    @MainActor
    func testBuildFlagsInDebugAllowOverridesAndDetectTestHost() {
        // Unit tests run the Debug configuration: these are the development values.
        XCTAssertTrue(BuildFlags.allowsLaunchOverrides)
        XCTAssertTrue(BuildFlags.isHostingUnitTests)
    }
}
