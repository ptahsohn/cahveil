import Foundation
import AppKit

/// Persisted configuration for 0.1: the protected-app list (UserDefaults, v1 format)
/// and the single protection mode. Replaced by the versioned ConfigurationStore in 0.2.
@MainActor
final class ProtectionStore: ObservableObject {
    static let shared = ProtectionStore()
    @Published private(set) var applications: [ProtectedApplication] = [] { didSet { save() } }
    @Published private(set) var idleTimeout: IdleTimeout = .standard

    private let defaults: UserDefaults
    private let domainName: String
    private let allowsLaunchOverrides: Bool
    private let launchArguments: [String: Any]
    private let applicationsKey = "cahveil.protectedApplications"
    private let pausedUntilKey = "cahveil.pausedUntil"
    private let idleTimeoutKey = "cahveil.idleTimeoutMinutes"

    /// - Parameters:
    ///   - domainName: the defaults domain that holds saved settings (the bundle ID for
    ///     `.standard`, the suite name for a suite).
    ///   - allowsLaunchOverrides: false in Release: a value given as a launch argument
    ///     (`-cahveil.protectedApplications …`) is ignored and the saved value is used.
    init(defaults: UserDefaults = .standard,
         domainName: String = Bundle.main.bundleIdentifier ?? "com.cahveil.app",
         allowsLaunchOverrides: Bool = BuildFlags.allowsLaunchOverrides,
         launchArguments: [String: Any] = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)) {
        self.defaults = defaults
        self.domainName = domainName
        self.allowsLaunchOverrides = allowsLaunchOverrides
        self.launchArguments = launchArguments
        // Unit tests run inside the app; they must never read or write real settings.
        if !BuildFlags.isHostingUnitTests {
            Self.migrateFromCahVaultLock(into: defaults, key: applicationsKey)
        }
        if let data = storedValue(forKey: applicationsKey) as? Data,
           let decoded = try? JSONDecoder().decode([ProtectedApplication].self, from: data) {
            // Assign the wrapper directly: loading must not write back (a launch-argument
            // override, as the smoke test uses, would otherwise become a saved setting).
            _applications = Published(initialValue: decoded.filter { !NonLockableApps.contains($0.bundleIdentifier) })
        }
        // Missing or unknown value: the default, never "no idle lock".
        if let minutes = storedValue(forKey: idleTimeoutKey) as? Int, let saved = IdleTimeout(rawValue: minutes) {
            _idleTimeout = Published(initialValue: saved)
        }
    }

    /// The app was called CahVaultLock (bundle id com.cahvaultlock.app) before it was
    /// renamed CahVeil. Copy its protected-app list once so users keep their setup.
    static func migrateFromCahVaultLock(into defaults: UserDefaults, key: String,
                                        legacy: UserDefaults? = UserDefaults(suiteName: "com.cahvaultlock.app")) {
        guard defaults.data(forKey: key) == nil,
              let old = legacy?.data(forKey: "cahvaultlock.protectedApplications") else { return }
        defaults.set(old, forKey: key)
    }

    var policies: [AppPolicy] {
        applications.filter(\.isEnabled).map {
            AppPolicy(bundleIdentifier: $0.bundleIdentifier, displayName: $0.displayName,
                      appearance: $0.privacyMode, relockOnSwitch: $0.relockOnSwitch,
                      idleTimeout: idleTimeout.seconds)
        }
    }

    /// Adding protection is never privileged: tightening needs no proof of identity.
    func add(_ app: NSRunningApplication) {
        guard let bundleID = app.bundleIdentifier,
              !NonLockableApps.contains(bundleID),
              !applications.contains(where: { $0.bundleIdentifier == bundleID }) else { return }
        applications.append(ProtectedApplication(bundleIdentifier: bundleID, displayName: app.localizedName ?? bundleID))
    }

    /// Call only after the engine authorised `.delist` (F-04.1).
    func remove(bundleIdentifier: String) {
        applications.removeAll { $0.bundleIdentifier == bundleIdentifier }
    }

    /// Call only inside an authorised settings session (F-04.2).
    func update(_ bundleIdentifier: String, _ change: (inout ProtectedApplication) -> Void) {
        guard let index = applications.firstIndex(where: { $0.bundleIdentifier == bundleIdentifier }) else { return }
        change(&applications[index])
    }

    /// Call only inside an authorised settings session (F-04.2).
    func setIdleTimeout(_ timeout: IdleTimeout) {
        idleTimeout = timeout
        defaults.set(timeout.rawValue, forKey: idleTimeoutKey)
    }

    // MARK: Protection mode (one persisted flag, F-04.3)

    func loadMode(now: Date = Date()) -> ProtectionMode {
        guard let until = storedValue(forKey: pausedUntilKey) as? Date, until > now else { return .active }
        return .paused(until: until)
    }

    func saveMode(_ mode: ProtectionMode) {
        if case .paused(let until?) = mode {
            defaults.set(until, forKey: pausedUntilKey)
        } else {
            // "Until next login" is deliberately not persisted.
            defaults.removeObject(forKey: pausedUntilKey)
        }
    }

    /// Hide every running app that is selected for protection, then report the names
    /// of apps that are still visible. `NSRunningApplication.hide()` returns false even
    /// when hiding succeeds (and for apps that are already hidden), so the result is
    /// judged by `isHidden` after a short delay, not by the return value (B-15).
    func hideSelectedRunningApplications(completion: @escaping @MainActor ([String]) -> Void) {
        let selectedIDs = Set(applications.filter(\.isEnabled).map(\.bundleIdentifier))
        let targets = NSWorkspace.shared.runningApplications.filter { app in
            guard let id = app.bundleIdentifier else { return false }
            return selectedIDs.contains(id) && id != Bundle.main.bundleIdentifier
        }
        targets.filter { !$0.isHidden }.forEach { _ = $0.hide() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            let stillVisible = targets.filter { !$0.isTerminated && !$0.isHidden }
            stillVisible.forEach { _ = $0.hide() } // one more try before reporting
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let failed = stillVisible.filter { !$0.isTerminated && !$0.isHidden }
                    .map { $0.localizedName ?? $0.bundleIdentifier ?? "Unknown application" }
                MainActor.assumeIsolated { completion(failed) }
            }
        }
    }

    /// The saved value for `key`. A launch argument for the same key wins only when
    /// launch overrides are allowed (Debug, for the smoke test).
    private func storedValue(forKey key: String) -> Any? {
        guard !allowsLaunchOverrides, launchArguments[key] != nil else { return defaults.object(forKey: key) }
        return defaults.persistentDomain(forName: domainName)?[key]
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(applications) else { return }
        defaults.set(data, forKey: applicationsKey)
    }
}
