import AppKit
import CoreGraphics

/// Read-only window queries through the public CoreGraphics window list.
/// Used to detect "app quit but process stayed alive" (F-03.4). The lock path
/// never depends on it (F-02.1).
enum WindowInspector {
    static func hasOnScreenWindows(pid: pid_t) -> Bool {
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return true // unknown: assume windows exist, so we do not clear state on bad data
        }
        return rows.contains { row in
            (row[kCGWindowOwnerPID as String] as? pid_t) == pid && (row[kCGWindowLayer as String] as? Int) == 0
        }
    }
}
