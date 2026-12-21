import Foundation
import os
import SQLite3

// Security Events store (F-11 store, DATA-MODELS §4 and §6, ROADMAP D7).
// 0.2 scope: data model, asynchronous write path, bounded retention, erase-all.
// The history screen and CSV export arrive in 0.3 (F-11.5).

/// One persisted security event. Never holds window titles, message content, file
/// names, typed text or images (F-11.2): details pass the allow-list at write time.
struct SecurityEvent: Equatable, Identifiable, Sendable {
    enum Outcome: String, Sendable {
        case success, failure, info
    }

    let id: UUID
    let timestamp: Date
    let type: SecurityEventType
    let bundleIdentifier: String?
    let appDisplayName: String?
    let outcome: Outcome
    let details: [String: String]

    /// Outcome is derived from the event type, so callers cannot mislabel it.
    static func outcome(for type: SecurityEventType) -> Outcome {
        switch type {
        case .unlockGranted, .authSucceeded, .privilegedActionAuthorised:
            return .success
        case .authFailed, .privilegedActionDenied, .degradedEntered:
            return .failure
        default:
            return .info
        }
    }
}

/// Retention limits (F-11.3): default 90 days and at most 10 000 events, oldest purged first.
struct SecurityEventRetention: Equatable, Sendable {
    static let allowedDays = 7...365
    static let defaultDays = 90
    static let defaultMaxCount = 10_000
    static let `default` = SecurityEventRetention(days: defaultDays)

    let days: Int
    let maxCount: Int

    /// `days` is clamped to 7...365. `maxCount` stays at 10 000 in the app; tests may lower it.
    init(days: Int, maxCount: Int = SecurityEventRetention.defaultMaxCount) {
        self.days = min(max(days, Self.allowedDays.lowerBound), Self.allowedDays.upperBound)
        self.maxCount = max(1, maxCount)
    }

    var maxAge: TimeInterval { TimeInterval(days) * 24 * 60 * 60 }
}

/// Backend for the store. Every call happens on the store's private serial queue.
protocol SecurityEventStorage: AnyObject {
    func insert(_ events: [SecurityEvent]) throws
    /// Deletes events older than `cutoff`, then keeps only the newest `maxCount`.
    func purge(olderThan cutoff: Date, keepingNewest maxCount: Int) throws
    /// Deletes every event and writes `events` in one transaction.
    func replaceAll(with events: [SecurityEvent]) throws
    /// Every stored event, oldest first.
    func allEvents() throws -> [SecurityEvent]
}

/// Appends engine events to persistent storage without blocking the lock path (F-11.1).
/// A storage failure is reported to the unified log and never affects locking.
final class SecurityEventStore: @unchecked Sendable {
    /// The app's store at `~/Library/Application Support/CahVeil/events.sqlite`.
    /// Opened on first use; if it cannot be opened, events still reach the unified log.
    static let shared: SecurityEventStore = {
        do {
            return SecurityEventStore(storage: try SQLiteEventStorage(url: try SecurityEventStore.defaultURL()))
        } catch {
            SecurityEventStore.logger.error("Security Events store unavailable: \(String(describing: error), privacy: .public)")
            return SecurityEventStore(storage: nil)
        }
    }()

    static func defaultURL() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        return support.appendingPathComponent("CahVeil", isDirectory: true)
            .appendingPathComponent("events.sqlite")
    }

    private static let logger = Logger(subsystem: "com.cahveil.app", category: "events")

    private let storage: SecurityEventStorage?
    private let queue = DispatchQueue(label: "com.cahveil.events", qos: .utility)
    private let now: () -> Date
    private let makeID: () -> UUID
    /// Read and written only on `queue`.
    private var retention: SecurityEventRetention

    init(storage: SecurityEventStorage?,
         retention: SecurityEventRetention = .default,
         now: @escaping () -> Date = { Date() },
         makeID: @escaping () -> UUID = { UUID() }) {
        self.storage = storage
        self.retention = retention
        self.now = now
        self.makeID = makeID
    }

    var isAvailable: Bool { storage != nil }

    /// Stamps, filters and queues one event. Returns immediately; the write happens on
    /// a background queue (F-11.1), followed by the retention purge (F-11.3).
    func append(_ record: SecurityEventRecord, appDisplayName: String? = nil) {
        let event = SecurityEvent(id: makeID(), timestamp: now(), type: record.type,
                                  bundleIdentifier: record.bundleIdentifier,
                                  appDisplayName: appDisplayName,
                                  outcome: SecurityEvent.outcome(for: record.type),
                                  details: SecurityEventLog.filteredDetails(record.details))
        let stamp = event.timestamp
        queue.async { [self] in
            guard let storage = self.storage else { return }
            do {
                try storage.insert([event])
                try storage.purge(olderThan: stamp.addingTimeInterval(-retention.maxAge),
                                  keepingNewest: retention.maxCount)
            } catch {
                Self.logger.error("Security event write failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Changes retention (days clamped to 7...365) and purges at once.
    func setRetention(_ newValue: SecurityEventRetention) {
        let stamp = now()
        queue.async { [self] in
            retention = newValue
            do {
                try storage?.purge(olderThan: stamp.addingTimeInterval(-newValue.maxAge),
                                   keepingNewest: newValue.maxCount)
            } catch {
                Self.logger.error("Security event purge failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Erases the log, leaving exactly one `logErased` event as its first row (F-11.4).
    /// Privileged: callers must only reach this after the engine authorised it.
    func eraseAll() {
        let marker = SecurityEvent(id: makeID(), timestamp: now(), type: .logErased,
                                   bundleIdentifier: nil, appDisplayName: nil,
                                   outcome: SecurityEvent.outcome(for: .logErased), details: [:])
        queue.async { [self] in
            do {
                try storage?.replaceAll(with: [marker])
            } catch {
                Self.logger.error("Security event erase failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Waits for every queued write. Used at quit and by tests; never on the lock path.
    func flush() {
        queue.sync {}
    }

    /// Every stored event, oldest first, after pending writes complete.
    func events() -> [SecurityEvent] {
        queue.sync { () -> [SecurityEvent] in
            do {
                return try storage?.allEvents() ?? []
            } catch {
                Self.logger.error("Security event read failed: \(String(describing: error), privacy: .public)")
                return []
            }
        }
    }
}

// MARK: - In-memory storage (tests, and a model for the SQLite behaviour)

final class InMemoryEventStorage: SecurityEventStorage {
    private(set) var rows: [SecurityEvent] = []

    init() {}

    func insert(_ events: [SecurityEvent]) throws {
        rows.append(contentsOf: events)
    }

    func purge(olderThan cutoff: Date, keepingNewest maxCount: Int) throws {
        rows = rows.filter { $0.timestamp >= cutoff }
        rows = ordered(rows)
        if rows.count > maxCount { rows.removeFirst(rows.count - maxCount) }
    }

    func replaceAll(with events: [SecurityEvent]) throws {
        rows = events
    }

    func allEvents() throws -> [SecurityEvent] {
        ordered(rows)
    }

    /// Oldest first; ties keep insertion order (like SQLite's rowid).
    private func ordered(_ events: [SecurityEvent]) -> [SecurityEvent] {
        events.enumerated()
            .sorted { ($0.element.timestamp, $0.offset) < ($1.element.timestamp, $1.offset) }
            .map(\.element)
    }
}

// MARK: - SQLite storage (DATA-MODELS §6)

enum SQLiteEventStorageError: Error, CustomStringConvertible {
    case sqlite(operation: String, code: Int32, message: String)

    var description: String {
        switch self {
        case let .sqlite(operation, code, message): return "\(operation) failed (\(code)): \(message)"
        }
    }
}

/// `events.sqlite`: table `events(id TEXT PK, ts REAL, type TEXT, bundle TEXT, name TEXT,
/// outcome TEXT, details TEXT)` with an index on `ts`, WAL mode, file mode 0600.
/// `secure_delete` is on so purged and erased rows are overwritten, not just unlinked.
final class SQLiteEventStorage: SecurityEventStorage {
    private var db: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let code = sqlite3_open_v2(url.path, &db, flags, nil)
        guard code == SQLITE_OK else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open"
            sqlite3_close(db)
            db = nil
            throw SQLiteEventStorageError.sqlite(operation: "open", code: code, message: message)
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        try execute("PRAGMA journal_mode=WAL;")
        try execute("PRAGMA secure_delete=ON;")
        try execute("""
            CREATE TABLE IF NOT EXISTS events(
                id TEXT PRIMARY KEY,
                ts REAL NOT NULL,
                type TEXT NOT NULL,
                bundle TEXT,
                name TEXT,
                outcome TEXT NOT NULL,
                details TEXT NOT NULL
            );
            """)
        try execute("CREATE INDEX IF NOT EXISTS events_ts ON events(ts);")
    }

    deinit {
        sqlite3_close(db)
    }

    func insert(_ events: [SecurityEvent]) throws {
        try transaction { try insertRows(events) }
    }

    func purge(olderThan cutoff: Date, keepingNewest maxCount: Int) throws {
        try transaction {
            try run("DELETE FROM events WHERE ts < ?;") { statement in
                sqlite3_bind_double(statement, 1, cutoff.timeIntervalSince1970)
            }
            try run("""
                DELETE FROM events WHERE rowid IN (
                    SELECT rowid FROM events ORDER BY ts DESC, rowid DESC LIMIT -1 OFFSET ?
                );
                """) { statement in
                sqlite3_bind_int64(statement, 1, Int64(maxCount))
            }
        }
    }

    func replaceAll(with events: [SecurityEvent]) throws {
        try transaction {
            try execute("DELETE FROM events;")
            try insertRows(events)
        }
    }

    func allEvents() throws -> [SecurityEvent] {
        let statement = try prepare("""
            SELECT id, ts, type, bundle, name, outcome, details FROM events ORDER BY ts ASC, rowid ASC;
            """)
        defer { sqlite3_finalize(statement) }
        var result: [SecurityEvent] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { throw error("select", step) }
            // Rows with an unknown type or outcome (written by a newer version) are skipped.
            guard let idText = text(statement, 0), let id = UUID(uuidString: idText),
                  let typeText = text(statement, 2), let type = SecurityEventType(rawValue: typeText),
                  let outcomeText = text(statement, 5), let outcome = SecurityEvent.Outcome(rawValue: outcomeText)
            else { continue }
            let details = text(statement, 6)
                .flatMap { $0.data(using: .utf8) }
                .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
            result.append(SecurityEvent(id: id,
                                        timestamp: Date(timeIntervalSince1970: sqlite3_column_double(statement, 1)),
                                        type: type,
                                        bundleIdentifier: text(statement, 3),
                                        appDisplayName: text(statement, 4),
                                        outcome: outcome,
                                        details: details))
        }
        return result
    }

    // MARK: Helpers

    private func insertRows(_ events: [SecurityEvent]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for event in events {
            let details = String(decoding: try encoder.encode(event.details), as: UTF8.self)
            try run("""
                INSERT INTO events(id, ts, type, bundle, name, outcome, details) VALUES (?, ?, ?, ?, ?, ?, ?);
                """) { statement in
                bind(statement, 1, event.id.uuidString)
                sqlite3_bind_double(statement, 2, event.timestamp.timeIntervalSince1970)
                bind(statement, 3, event.type.rawValue)
                bind(statement, 4, event.bundleIdentifier)
                bind(statement, 5, event.appDisplayName)
                bind(statement, 6, event.outcome.rawValue)
                bind(statement, 7, details)
            }
        }
    }

    private func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE;")
        do {
            try body()
            try execute("COMMIT;")
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    private func execute(_ sql: String) throws {
        let code = sqlite3_exec(db, sql, nil, nil, nil)
        guard code == SQLITE_OK else { throw error("exec", code) }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer? {
        var statement: OpaquePointer?
        let code = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard code == SQLITE_OK else {
            sqlite3_finalize(statement)
            throw error("prepare", code)
        }
        return statement
    }

    private func run(_ sql: String, bindings: (OpaquePointer?) -> Void) throws {
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        bindings(statement)
        let code = sqlite3_step(statement)
        guard code == SQLITE_DONE else { throw error("step", code) }
    }

    private func bind(_ statement: OpaquePointer?, _ index: Int32, _ value: String?) {
        if let value {
            sqlite3_bind_text(statement, index, value, -1, Self.transient)
        } else {
            sqlite3_bind_null(statement, index)
        }
    }

    private func text(_ statement: OpaquePointer?, _ column: Int32) -> String? {
        guard let pointer = sqlite3_column_text(statement, column) else { return nil }
        return String(cString: pointer)
    }

    private func error(_ operation: String, _ code: Int32) -> SQLiteEventStorageError {
        let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "no database"
        return .sqlite(operation: operation, code: code, message: message)
    }
}
