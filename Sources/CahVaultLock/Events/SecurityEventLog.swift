import Foundation
import os

/// 0.1 event sink: writes security events to the unified log (subsystem
/// `com.cahvaultlock.app`, category `security`). The persistent, user-visible
/// Security Events store replaces this in 0.2 (F-11). No message content, window
/// titles or typed text is ever recorded; only allow-listed detail keys pass.
enum SecurityEventLog {
    private static let logger = Logger(subsystem: "com.cahvaultlock.app", category: "security")
    static let allowedDetailKeys: Set<String> = ["reason", "method", "failureCount", "durationSeconds", "action", "outcome", "freshAuth"]

    static func filteredDetails(_ details: [String: String]) -> [String: String] {
        details.filter { allowedDetailKeys.contains($0.key) }
    }

    static func record(_ event: SecurityEventRecord) {
        let details = filteredDetails(event.details)
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: " ")
        logger.notice("\(event.type.rawValue, privacy: .public) app=\(event.bundleIdentifier ?? "-", privacy: .public) \(details, privacy: .public)")
    }
}
