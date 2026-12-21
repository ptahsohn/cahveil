import Foundation
import os

/// Event sink for the runtime: writes every security event to the unified log
/// (subsystem `com.cahveil.app`, category `security`) and to the persistent
/// Security Events store (F-11, `SecurityEventStore`). No message content, window
/// titles or typed text is ever recorded; only allow-listed detail keys pass.
enum SecurityEventLog {
    private static let logger = Logger(subsystem: "com.cahveil.app", category: "security")
    /// DATA-MODELS §4. Anything else is dropped at write time.
    static let allowedDetailKeys: Set<String> = [
        "reason", "method", "failureCount", "durationSeconds", "action", "outcome", "freshAuth",
        "preset", "field", "agentStatus", "snapshotID", "exitCode",
    ]

    static func filteredDetails(_ details: [String: String]) -> [String: String] {
        details.filter { allowedDetailKeys.contains($0.key) }
    }

    static func record(_ event: SecurityEventRecord, appDisplayName: String? = nil,
                       store: SecurityEventStore = .shared) {
        let details = filteredDetails(event.details)
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: " ")
        logger.notice("\(event.type.rawValue, privacy: .public) app=\(event.bundleIdentifier ?? "-", privacy: .public) \(details, privacy: .public)")
        store.append(event, appDisplayName: appDisplayName)
    }
}
