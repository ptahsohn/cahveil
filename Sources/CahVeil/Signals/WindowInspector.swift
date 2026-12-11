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

extension WindowInspector {
    /// Frames of an app's normal windows in AppKit screen coordinates (bottom-left
    /// origin), largest first. `onScreenOnly` false also finds windows of a hidden app.
    /// Used only to shape the veil; locking never depends on it (F-02.1).
    static func windowFrames(pid: pid_t, onScreenOnly: Bool, limit: Int = 4) -> [CGRect] {
        let options: CGWindowListOption = onScreenOnly ? [.optionOnScreenOnly, .excludeDesktopElements] : [.optionAll, .excludeDesktopElements]
        guard let rows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]],
              let primary = NSScreen.screens.first?.frame else { return [] }
        let frames: [CGRect] = rows.compactMap { row in
            guard (row[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  (row[kCGWindowLayer as String] as? Int) == 0,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let b = row[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"], let w = b["Width"], let h = b["Height"],
                  w > 160, h > 100 else { return nil }
            // CoreGraphics: top-left origin of the primary display. AppKit: bottom-left.
            return CGRect(x: x, y: primary.height - (y + h), width: w, height: h)
        }
        // Keep only frames that intersect a current display.
        let visible = frames.filter { f in NSScreen.screens.contains { $0.frame.intersects(f) } }
        var unique: [CGRect] = []
        for f in visible.sorted(by: { $0.width * $0.height > $1.width * $1.height }) where !unique.contains(f) {
            unique.append(f)
        }
        return Array(unique.prefix(limit))
    }
}
