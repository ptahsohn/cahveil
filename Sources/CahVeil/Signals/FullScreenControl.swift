import ApplicationServices

/// Fallback for full-screen apps when the input filter is not running (F-01.9):
/// take the app's windows out of full screen through Accessibility so `hide()` works.
/// Jarring, so it is used only when the filter is unavailable.
enum FullScreenControl {
    /// Returns true if at least one window was asked to leave full screen.
    @discardableResult
    static func exitFullScreen(pid: pid_t) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return false }
        var changed = false
        for window in windows {
            var flag: CFTypeRef?
            if AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &flag) == .success,
               (flag as? Bool) == true,
               AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, kCFBooleanFalse) == .success {
                changed = true
            }
        }
        return changed
    }
}
