import XCTest
@testable import CahVaultLock

final class RuntimeSupportTests: XCTestCase {
    // T-EVT-01 (0.1 sink): only allow-listed detail keys are recorded.
    func testEventDetailsAreFilteredToAllowList() {
        let filtered = SecurityEventLog.filteredDetails(["reason": "idle", "windowTitle": "Secret chat", "typed": "hunter2"])
        XCTAssertEqual(filtered, ["reason": "idle"])
    }

    // F-04.3/F-04.4: one persisted mode; timed pauses survive relaunch, "until login" does not.
    @MainActor
    func testProtectionModePersistence() {
        let defaults = UserDefaults(suiteName: "cahvaultlock.tests.\(UUID().uuidString)")!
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
        for id in ["com.apple.finder", "com.apple.Terminal", "com.apple.ActivityMonitor", "com.apple.systempreferences", "com.cahvaultlock.app"] {
            XCTAssertTrue(NonLockableApps.contains(id), id)
        }
    }
}
