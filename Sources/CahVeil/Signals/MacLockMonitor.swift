import AppKit

/// Reports when the Mac is left unattended: sleep, screen lock, screen saver, or a
/// switch to another user (F-09.1). There is no "unlocked" report on purpose: waking or
/// unlocking the Mac never unlocks an app (F-09.2).
@MainActor
final class MacLockMonitor: NSObject {
    var onLock: ((MacLockTrigger) -> Void)?
    private var started = false

    // Sent by macOS but not declared in any public header. Another process could post
    // them too; the only effect would be locking apps, so a forged one fails closed.
    static let screenIsLocked = Notification.Name("com.apple.screenIsLocked")
    static let screenSaverDidStart = Notification.Name("com.apple.screensaver.didstart")

    func start() {
        guard !started else { return }
        started = true
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionResigned), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        // AppKit holds distributed notifications back while an app is not active, and
        // CahVeil almost never is. Without .deliverImmediately the lock would come late.
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(screenLocked), name: Self.screenIsLocked,
                                object: nil, suspensionBehavior: .deliverImmediately)
        distributed.addObserver(self, selector: #selector(screenSaverStarted), name: Self.screenSaverDidStart,
                                object: nil, suspensionBehavior: .deliverImmediately)
    }

    @objc private func willSleep() { onLock?(.sleep) }
    @objc private func sessionResigned() { onLock?(.userSwitch) }
    @objc private func screenLocked() { onLock?(.screenLock) }
    @objc private func screenSaverStarted() { onLock?(.screenSaver) }
}
