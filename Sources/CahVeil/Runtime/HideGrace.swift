import Foundation

/// How long the once-a-second checks wait for macOS to finish hiding an app before they
/// treat it as refusing to hide. Hiding takes a moment, so a check that lands in between
/// would cover the screen and log `hideFailed` for a hide that is still in progress.
///
/// The wait counts from the first request and repeated requests never restart it, so an
/// app that keeps coming back cannot stay uncovered by being hidden again and again. It
/// ends once the app has been seen off screen. An app showing itself without a request
/// waiting is covered at once. Every request the runtime notes here also gets its own
/// 0.5 s check (`verifyHidden`), which covers the app if it is still visible.
/// Times are system uptime: changing the Mac's clock cannot stretch the wait.
struct HideGrace: Equatable {
    static let duration: TimeInterval = 0.5

    private var firstAskedAt: [String: TimeInterval] = [:]

    /// CahVeil asked macOS to hide the app.
    mutating func asked(_ bundleIdentifier: String, at uptime: TimeInterval) {
        if firstAskedAt[bundleIdentifier] == nil { firstAskedAt[bundleIdentifier] = uptime }
    }

    /// The app was seen off screen, or was unlocked: the next request starts a new wait.
    mutating func ended(_ bundleIdentifier: String) { firstAskedAt[bundleIdentifier] = nil }

    /// Forgets every app that is no longer locked.
    mutating func keep(only locked: Set<String>) {
        firstAskedAt = firstAskedAt.filter { locked.contains($0.key) }
    }

    func isWaiting(_ bundleIdentifier: String, at uptime: TimeInterval) -> Bool {
        guard let asked = firstAskedAt[bundleIdentifier] else { return false }
        return uptime - asked < Self.duration
    }
}
