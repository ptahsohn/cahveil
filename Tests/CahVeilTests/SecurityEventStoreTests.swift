import XCTest
@testable import CahVeil

/// Security Events store (F-11 store, TEST-PLAN §4.5 T-EVT-01…04).
final class SecurityEventStoreTests: XCTestCase {
    private var tempDirectory: URL!

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cahveil-events-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    private func sqliteStorage() throws -> SQLiteEventStorage {
        try SQLiteEventStorage(url: tempDirectory.appendingPathComponent("events.sqlite"))
    }

    /// Runs a check against both backends, so the in-memory model and SQLite agree.
    private func forEachBackend(_ body: (SecurityEventStorage, String) throws -> Void) throws {
        try body(InMemoryEventStorage(), "memory")
        try body(try sqliteStorage(), "sqlite")
    }

    // MARK: T-EVT-01

    func testDetailKeysOutsideAllowListAreDropped() throws {
        try forEachBackend { storage, name in
            let store = SecurityEventStore(storage: storage)
            store.append(.init(.authFailed, "net.whatsapp.WhatsApp",
                               ["failureCount": "2", "windowTitle": "Secret chat", "typed": "hunter2", "fileName": "plan.pages"]),
                         appDisplayName: "WhatsApp")
            let events = store.events()
            XCTAssertEqual(events.count, 1, name)
            XCTAssertEqual(events.first?.details, ["failureCount": "2"], name)
            XCTAssertEqual(events.first?.bundleIdentifier, "net.whatsapp.WhatsApp", name)
            XCTAssertEqual(events.first?.appDisplayName, "WhatsApp", name)
        }
    }

    func testForbiddenContentNeverReachesTheDatabaseFile() throws {
        let store = SecurityEventStore(storage: try sqliteStorage())
        store.append(.init(.lockShown, "com.apple.TextEdit", ["windowTitle": "Secret chat", "reason": "activation"]))
        store.flush()
        let files = try FileManager.default.contentsOfDirectory(at: tempDirectory, includingPropertiesForKeys: nil)
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let bytes = try Data(contentsOf: file)
            XCTAssertNil(bytes.range(of: Data("Secret chat".utf8)), file.lastPathComponent)
            XCTAssertNil(bytes.range(of: Data("windowTitle".utf8)), file.lastPathComponent)
        }
    }

    // MARK: T-EVT-02

    func testRetentionPurgesByAge() throws {
        try forEachBackend { storage, name in
            let clock = MutableClock()
            let store = SecurityEventStore(storage: storage, now: { clock.now })
            store.append(.init(.lockShown, "a"))
            clock.advance(days: 60)
            store.append(.init(.lockShown, "b"))
            clock.advance(days: 31) // first event is now 91 days old
            store.append(.init(.lockShown, "c"))
            XCTAssertEqual(store.events().map(\.bundleIdentifier), ["b", "c"], name)
        }
    }

    func testRetentionPurgesOldestBeyondMaxCount() throws {
        try forEachBackend { storage, name in
            let clock = MutableClock()
            let store = SecurityEventStore(storage: storage, retention: .init(days: 90, maxCount: 5),
                                           now: { clock.now })
            for index in 0..<8 {
                store.append(.init(.lockShown, "app\(index)"))
                clock.advance(seconds: 1)
            }
            XCTAssertEqual(store.events().map(\.bundleIdentifier), ["app3", "app4", "app5", "app6", "app7"], name)
        }
    }

    func testEventsWithTheSameTimestampKeepInsertionOrderWhenTrimmed() throws {
        try forEachBackend { storage, name in
            let fixed = Date(timeIntervalSince1970: 1_800_000_000)
            let store = SecurityEventStore(storage: storage, retention: .init(days: 90, maxCount: 2),
                                           now: { fixed })
            store.append(.init(.lockShown, "first"))
            store.append(.init(.lockShown, "second"))
            store.append(.init(.lockShown, "third"))
            XCTAssertEqual(store.events().map(\.bundleIdentifier), ["second", "third"], name)
        }
    }

    func testRetentionDefaultsAndClamps() {
        XCTAssertEqual(SecurityEventRetention.default.days, 90)
        XCTAssertEqual(SecurityEventRetention.default.maxCount, 10_000)
        XCTAssertEqual(SecurityEventRetention(days: 1).days, 7)
        XCTAssertEqual(SecurityEventRetention(days: 1000).days, 365)
        XCTAssertEqual(SecurityEventRetention(days: 30).days, 30)
    }

    func testShorterRetentionPurgesImmediately() throws {
        try forEachBackend { storage, name in
            let clock = MutableClock()
            let store = SecurityEventStore(storage: storage, now: { clock.now })
            store.append(.init(.lockShown, "old"))
            clock.advance(days: 10)
            store.append(.init(.lockShown, "new"))
            store.setRetention(.init(days: 7))
            XCTAssertEqual(store.events().map(\.bundleIdentifier), ["new"], name)
        }
    }

    // MARK: T-EVT-03

    func testEraseAllLeavesExactlyOneLogErasedRow() throws {
        try forEachBackend { storage, name in
            let store = SecurityEventStore(storage: storage)
            for _ in 0..<5 { store.append(.init(.authFailed, "app", ["failureCount": "1"])) }
            store.eraseAll()
            let events = store.events()
            XCTAssertEqual(events.count, 1, name)
            XCTAssertEqual(events.first?.type, .logErased, name)
            XCTAssertNil(events.first?.bundleIdentifier, name)
            XCTAssertEqual(events.first?.details, [:], name)

            store.append(.init(.lockShown, "after"))
            XCTAssertEqual(store.events().map(\.type), [.logErased, .lockShown], name)
        }
    }

    // MARK: T-EVT-04

    func testAppendDoesNotWaitForASlowStore() {
        let storage = BlockingEventStorage()
        let store = SecurityEventStore(storage: storage)
        let start = Date()
        for _ in 0..<100 { store.append(.init(.lockShown, "app")) }
        let elapsed = Date().timeIntervalSince(start)
        // The storage is still blocked on the first write, yet every append has returned.
        XCTAssertLessThan(elapsed, 1.0)
        XCTAssertLessThanOrEqual(storage.insertedCount, 1)
        storage.release()
        store.flush()
        XCTAssertEqual(storage.insertedCount, 100)
    }

    func testStorageFailureDoesNotThrowToTheCaller() {
        let store = SecurityEventStore(storage: FailingEventStorage())
        store.append(.init(.lockShown, "app"))
        store.eraseAll()
        store.flush()
        XCTAssertEqual(store.events(), [])
        let unavailable = SecurityEventStore(storage: nil)
        unavailable.append(.init(.lockShown, "app"))
        XCTAssertFalse(unavailable.isAvailable)
        XCTAssertEqual(unavailable.events(), [])
    }

    // MARK: Persistence (DATA-MODELS §6)

    func testSQLiteRoundTripSurvivesReopen() throws {
        let url = tempDirectory.appendingPathComponent("events.sqlite")
        let stamp = Date(timeIntervalSince1970: 1_800_000_000.25)
        let id = UUID()
        do {
            let store = SecurityEventStore(storage: try SQLiteEventStorage(url: url),
                                           now: { stamp }, makeID: { id })
            store.append(.init(.privilegedActionDenied, nil, ["action": "quit", "reason": "cancelled"]))
            store.flush()
        }
        let reopened = SecurityEventStore(storage: try SQLiteEventStorage(url: url))
        XCTAssertEqual(reopened.events(), [
            SecurityEvent(id: id, timestamp: stamp, type: .privilegedActionDenied, bundleIdentifier: nil,
                          appDisplayName: nil, outcome: .failure, details: ["action": "quit", "reason": "cancelled"]),
        ])
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
    }

    func testOutcomeIsDerivedFromType() {
        XCTAssertEqual(SecurityEvent.outcome(for: .unlockGranted), .success)
        XCTAssertEqual(SecurityEvent.outcome(for: .authSucceeded), .success)
        XCTAssertEqual(SecurityEvent.outcome(for: .privilegedActionAuthorised), .success)
        XCTAssertEqual(SecurityEvent.outcome(for: .authFailed), .failure)
        XCTAssertEqual(SecurityEvent.outcome(for: .privilegedActionDenied), .failure)
        XCTAssertEqual(SecurityEvent.outcome(for: .lockShown), .info)
        XCTAssertEqual(SecurityEvent.outcome(for: .logErased), .info)
    }
}

// MARK: - Test doubles

private final class MutableClock {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_800_000_000)

    var now: Date {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    func advance(seconds: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        current = current.addingTimeInterval(seconds)
    }

    func advance(days: Int) {
        advance(seconds: TimeInterval(days) * 24 * 60 * 60)
    }
}

/// Blocks every write until `release()`, like a disk that has stalled.
private final class BlockingEventStorage: SecurityEventStorage {
    private let gate = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var count = 0
    private var released = false

    var insertedCount: Int {
        lock.lock(); defer { lock.unlock() }
        return count
    }

    func release() {
        lock.lock()
        released = true
        lock.unlock()
        gate.signal()
    }

    func insert(_ events: [SecurityEvent]) throws {
        lock.lock()
        let mustWait = !released
        lock.unlock()
        if mustWait { gate.wait() }
        lock.lock()
        count += events.count
        lock.unlock()
    }

    func purge(olderThan cutoff: Date, keepingNewest maxCount: Int) throws {}
    func replaceAll(with events: [SecurityEvent]) throws {}
    func allEvents() throws -> [SecurityEvent] { [] }
}

private struct StorageFailure: Error {}

private final class FailingEventStorage: SecurityEventStorage {
    func insert(_ events: [SecurityEvent]) throws { throw StorageFailure() }
    func purge(olderThan cutoff: Date, keepingNewest maxCount: Int) throws { throw StorageFailure() }
    func replaceAll(with events: [SecurityEvent]) throws { throw StorageFailure() }
    func allEvents() throws -> [SecurityEvent] { throw StorageFailure() }
}
