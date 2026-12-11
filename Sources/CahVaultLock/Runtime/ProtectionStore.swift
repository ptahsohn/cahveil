import Foundation
import AppKit

/// Persisted configuration for 0.1: the protected-app list (UserDefaults, v1 format)
/// and the single protection mode. Replaced by the versioned ConfigurationStore in 0.2.
@MainActor
final class ProtectionStore: ObservableObject {
    static let shared = ProtectionStore()
    @Published private(set) var applications: [ProtectedApplication] = [] { didSet { save() } }

    private let defaults: UserDefaults
    private let applicationsKey = "cahvaultlock.protectedApplications"
    private let pausedUntilKey = "cahvaultlock.pausedUntil"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: applicationsKey),
           let decoded = try? JSONDecoder().decode([ProtectedApplication].self, from: data) {
            applications = decoded.filter { !NonLockableApps.contains($0.bundleIdentifier) }
        }
    }

    var policies: [AppPolicy] {
        applications.filter(\.isEnabled).map {
            AppPolicy(bundleIdentifier: $0.bundleIdentifier, displayName: $0.displayName,
                      appearance: $0.privacyMode, relockOnSwitch: $0.relockOnSwitch)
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

    // MARK: Protection mode (one persisted flag, F-04.3)

    func loadMode(now: Date = Date()) -> ProtectionMode {
        guard let until = defaults.object(forKey: pausedUntilKey) as? Date, until > now else { return .active }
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

    /// Hide every running app that is selected for protection.
    /// Returns names macOS refused to hide so the caller can fail safely.
    func hideSelectedRunningApplications() -> [String] {
        let selectedIDs = Set(applications.filter(\.isEnabled).map(\.bundleIdentifier))
        return NSWorkspace.shared.runningApplications
            .filter { app in
                guard let id = app.bundleIdentifier else { return false }
                return selectedIDs.contains(id) && id != Bundle.main.bundleIdentifier
            }
            .compactMap { app in app.hide() ? nil : (app.localizedName ?? app.bundleIdentifier ?? "Unknown application") }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(applications) else { return }
        defaults.set(data, forKey: applicationsKey)
    }
}
