import AppKit
import CoreGraphics

struct TargetWindow: Equatable {
    let frame: CGRect
    let windowID: CGWindowID
}

/// Uses the public CoreGraphics window-list API to locate an on-screen normal window.
/// Accessibility permission may be needed for richer per-window tracking in later iterations.
final class WindowGeometryService {
    func frontmostWindow(for processID: pid_t) -> TargetWindow? {
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let candidates: [TargetWindow] = rows.compactMap { row in
            guard (row[kCGWindowOwnerPID as String] as? pid_t) == processID,
                  (row[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = row[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = bounds["X"], let y = bounds["Y"],
                  let width = bounds["Width"], let height = bounds["Height"],
                  width > 160, height > 100,
                  let number = row[kCGWindowNumber as String] as? NSNumber else { return nil }
            return TargetWindow(frame: CGRect(x: x, y: y, width: width, height: height), windowID: CGWindowID(number.uint32Value))
        }
        return candidates.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }
}
