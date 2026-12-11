import AppKit
import Combine

@MainActor
final class ProtectionCoordinator: ObservableObject {
    static let shared = ProtectionCoordinator()
    @Published var isProtectionEnabled = true
    private var subscriptions = Set<AnyCancellable>()
    private let store = ProtectionStore.shared
    private let geometry = WindowGeometryService()
    private var shieldWindows: [String: PrivacyShieldWindow] = [:]
    private var authWindow: AuthenticationCardWindow?
    private var authenticated = Set<String>()
    private var currentProtectedBundleID: String?

    private init() {}

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .compactMap { $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication }
            .receive(on: RunLoop.main)
            .sink { [weak self] app in self?.handleActivation(app) }
            .store(in: &subscriptions)
        center.publisher(for: NSWorkspace.didDeactivateApplicationNotification)
            .compactMap { $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication }
            .receive(on: RunLoop.main)
            .sink { [weak self] app in self?.handleDeactivation(app) }
            .store(in: &subscriptions)
        center.publisher(for: NSWorkspace.didTerminateApplicationNotification)
            .compactMap { $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication }
            .receive(on: RunLoop.main)
            .sink { [weak self] app in
                guard let id = app.bundleIdentifier else { return }
                self?.authenticated.remove(id)
                self?.shieldWindows[id]?.close()
                self?.shieldWindows[id] = nil
            }
            .store(in: &subscriptions)
    }

    private func handleActivation(_ app: NSRunningApplication) {
        guard isProtectionEnabled, store.isProtectionEnabled,
              let id = app.bundleIdentifier,
              let policy = store.policy(for: id) else { return }
        currentProtectedBundleID = id
        guard !authenticated.contains(id) else { return }
        guard let target = showShield(for: app, policy: policy) else { return }
        showAuthentication(for: policy, targetFrame: target.frame)
    }

    private func handleDeactivation(_ app: NSRunningApplication) {
        guard let id = app.bundleIdentifier,
              let policy = store.policy(for: id), policy.relockOnSwitch else {
            if let id = app.bundleIdentifier { shieldWindows[id]?.orderOut(nil) }
            return
        }
        // Do not leave a floating privacy panel above unrelated applications.
        // It is re-ordered above the protected window as soon as that app activates again.
        shieldWindows[id]?.orderOut(nil)
        authWindow?.close(); authWindow = nil
        guard authenticated.contains(id) else { return }
        authenticated.remove(id)
    }

    private func showShield(for app: NSRunningApplication, policy: ProtectedApplication) -> TargetWindow? {
        guard let target = geometry.frontmostWindow(for: app.processIdentifier) else { return nil }
        shieldWindows[policy.bundleIdentifier]?.close()
        guard policy.privacyMode != .minimal else { return target }
        let shield = PrivacyShieldWindow(frame: target.frame, mode: policy.privacyMode)
        shield.orderFrontRegardless()
        shieldWindows[policy.bundleIdentifier] = shield
        return target
    }

    private func showAuthentication(for policy: ProtectedApplication, targetFrame: CGRect) {
        authWindow?.close()
        authWindow = AuthenticationCardWindow(appName: policy.displayName, targetFrame: targetFrame) { [weak self] in
            AuthenticationService.shared.authenticate { success in
                guard success, let self else { return }
                self.authenticated.insert(policy.bundleIdentifier)
                self.shieldWindows[policy.bundleIdentifier]?.close()
                self.shieldWindows[policy.bundleIdentifier] = nil
                self.authWindow?.close(); self.authWindow = nil
            }
        }
    }
}
