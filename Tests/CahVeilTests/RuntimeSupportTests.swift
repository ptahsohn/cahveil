import XCTest
@testable import CahVeil

final class RuntimeSupportTests: XCTestCase {
    /// macOS writes an empty file for a removed domain a moment later, so also sweep
    /// every throwaway test domain once this class has finished (and before it starts).
    private static func sweepTestPreferences() {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for file in files where file.hasPrefix("cahveil.tests.") && file.hasSuffix(".plist") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        }
    }
    override class func setUp() { super.setUp(); sweepTestPreferences() }
    override class func tearDown() {
        Thread.sleep(forTimeInterval: 1) // let cfprefsd finish its writes
        sweepTestPreferences()
        super.tearDown()
    }

    /// A throwaway settings domain that is deleted when the test ends, so test runs
    /// leave nothing in ~/Library/Preferences.
    private func temporaryDefaults(_ prefix: String) -> (defaults: UserDefaults, name: String) {
        let name = "cahveil.tests.\(prefix)\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock {
            defaults.removePersistentDomain(forName: name)
            CFPreferencesAppSynchronize(name as CFString)
            let plist = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Preferences/\(name).plist")
            try? FileManager.default.removeItem(at: plist)
        }
        return (defaults, name)
    }

    // T-EVT-01 (0.1 sink): only allow-listed detail keys are recorded.
    func testEventDetailsAreFilteredToAllowList() {
        let filtered = SecurityEventLog.filteredDetails(["reason": "idle", "windowTitle": "Secret chat", "typed": "hunter2"])
        XCTAssertEqual(filtered, ["reason": "idle"])
    }

    // F-04.3/F-04.4: one persisted mode; timed pauses survive relaunch, "until login" does not.
    @MainActor
    func testProtectionModePersistence() {
        let defaults = temporaryDefaults("").defaults
        let store = ProtectionStore(defaults: defaults)
        let now = Date()
        XCTAssertEqual(store.loadMode(now: now), .active)

        store.saveMode(.paused(until: now.addingTimeInterval(600)))
        XCTAssertEqual(store.loadMode(now: now), .paused(until: now.addingTimeInterval(600)))
        XCTAssertEqual(store.loadMode(now: now.addingTimeInterval(601)), .active)

        store.saveMode(.paused(until: nil))
        XCTAssertEqual(store.loadMode(now: now), .active)
    }

    // F-09.3: default 5 minutes, saved choice survives relaunch, nonsense falls back to the default.
    @MainActor
    func testIdleTimeoutPersistence() {
        let defaults = temporaryDefaults("idle.").defaults
        defaults.set(Data(#"[{"bundleIdentifier":"com.apple.TextEdit","displayName":"TextEdit"}]"#.utf8), forKey: "cahveil.protectedApplications")
        let store = ProtectionStore(defaults: defaults)
        XCTAssertEqual(store.idleTimeout, .fiveMinutes)
        XCTAssertEqual(store.policies.first?.idleTimeout, 300)

        store.setIdleTimeout(.never)
        XCTAssertNil(store.policies.first?.idleTimeout)
        XCTAssertEqual(ProtectionStore(defaults: defaults).idleTimeout, .never)

        defaults.set(7, forKey: "cahveil.idleTimeoutMinutes")
        XCTAssertEqual(ProtectionStore(defaults: defaults).idleTimeout, .fiveMinutes)
    }

    /// If macOS stopped accepting the "any input" event type, idle would read 0 for ever.
    func testAnyInputEventTypeExists() {
        XCTAssertNotNil(CGEventType(rawValue: ~0))
    }

    @MainActor
    func testSleepAndUserSwitchReachTheMonitor() {
        let monitor = MacLockMonitor()
        var seen: [MacLockTrigger] = []
        monitor.onLock = { seen.append($0) }
        monitor.start()
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        XCTAssertEqual(seen, [.sleep, .userSwitch])
    }

    func testNonLockableListCoversRecoveryTools() {
        for id in ["com.apple.finder", "com.apple.Terminal", "com.apple.ActivityMonitor", "com.apple.systempreferences", "com.cahveil.app"] {
            XCTAssertTrue(NonLockableApps.contains(id), id)
        }
    }

    @MainActor
    func testSettingsMigrateFromCahVaultLock() {
        let legacy = temporaryDefaults("legacy.").defaults
        let current = temporaryDefaults("current.").defaults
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
        let defaults = temporaryDefaults("load.").defaults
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
        let (defaults, suite) = temporaryDefaults("override.")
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
