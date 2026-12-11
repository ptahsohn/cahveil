import Foundation
import AppKit

@MainActor
final class ProtectionStore: ObservableObject {
    static let shared = ProtectionStore()
    @Published var applications: [ProtectedApplication] = [] { didSet { save() } }
    @Published var isProtectionEnabled = true
    private let key = "cahvaultlock.protectedApplications"

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([ProtectedApplication].self, from: data) {
            applications = decoded
        }
    }

    func add(_ app: NSRunningApplication) {
        guard let bundleID = app.bundleIdentifier,
              !applications.contains(where: { $0.bundleIdentifier == bundleID }) else { return }
        let name = app.localizedName ?? bundleID
        applications.append(ProtectedApplication(bundleIdentifier: bundleID, displayName: name))
    }

    /// Delisting removes the app from CahVaultLock's protection set. This is the
    /// deliberate path for users who want to use an app normally while CahVaultLock is running.
    func remove(_ app: ProtectedApplication) { applications.removeAll { $0.id == app.id } }

    /// Hide every currently running app that remains selected for protection.
    /// Returns app names that macOS refused to hide so the caller can fail safely.
    func hideSelectedRunningApplications() -> [String] {
        let selectedIDs = Set(applications.filter { $0.isEnabled }.map(\.bundleIdentifier))
        let running = NSWorkspace.shared.runningApplications.filter { app in
            guard let bundleID = app.bundleIdentifier else { return false }
            return selectedIDs.contains(bundleID) && bundleID != Bundle.main.bundleIdentifier
        }

        return running.compactMap { app in
            guard !app.hide() else { return nil }
            return app.localizedName ?? app.bundleIdentifier ?? "Unknown application"
        }
    }
    func policy(for bundleID: String) -> ProtectedApplication? {
        applications.first { $0.bundleIdentifier == bundleID && $0.isEnabled }
    }
    private func save() {
        guard let data = try? JSONEncoder().encode(applications) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
