import AppKit
import ServiceManagement

/// Opening CahVeil at login (F-10.1, F-10.2). macOS keeps the login item itself; the
/// policy runtime's startup scan does the locking once CahVeil is open.
///
/// On by default. Turning it on is free; turning it off goes through the engine as a
/// privileged action. System Settings › General › Login Items can always switch it off
/// too, and CahVeil then says so instead of quietly adding itself back.
@MainActor
final class LoginItem: ObservableObject {
    static let shared = LoginItem()

    enum State: Equatable {
        case on
        case off
        /// CahVeil should open at login, but it was switched off in System Settings.
        case blockedInSystemSettings
        /// Not in an Applications folder (a development build): macOS would remember the wrong copy.
        case notInstalled
    }

    @Published private(set) var state: State = .off
    /// Why the last attempt to turn it on failed, in macOS's words.
    @Published private(set) var failure: String?

    private static let wantedKey = "cahveil.launchAtLogin"
    private static let registeredBuildKey = "cahveil.loginItemBuild"
    private let defaults = UserDefaults.standard
    private let isInstalled = SelfInstaller.isInApplications(
        bundlePath: Bundle.main.bundlePath, homeDirectory: FileManager.default.homeDirectoryForCurrentUser)

    /// A missing setting means on.
    private var isWanted: Bool { defaults.object(forKey: Self.wantedKey) as? Bool ?? true }

    private var build: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] ?? "?") (\(info?["CFBundleVersion"] ?? "?"))"
    }

    // MARK: Rules (pure, unit-tested)

    /// Register at launch only once per build. An update can lose the registration
    /// (an ad-hoc signed build is a new app to macOS), so a new build registers again;
    /// the same build finding itself removed means the user removed it.
    nonisolated static func shouldRegister(isInstalled: Bool, isWanted: Bool, status: SMAppService.Status,
                                           registeredBuild: String?, build: String) -> Bool {
        guard isInstalled, isWanted else { return false }
        switch status {
        case .notRegistered, .notFound: return registeredBuild != build
        case .enabled, .requiresApproval: return false
        @unknown default: return false
        }
    }

    nonisolated static func state(isInstalled: Bool, isWanted: Bool, status: SMAppService.Status) -> State {
        guard isInstalled else { return .notInstalled }
        if status == .enabled { return .on }
        return isWanted ? .blockedInSystemSettings : .off
    }

    // MARK: Actions

    /// At launch, after protection has started.
    func start() {
        guard !BuildFlags.isSmokeTest else { return }
        if Self.shouldRegister(isInstalled: isInstalled, isWanted: isWanted, status: SMAppService.mainApp.status,
                               registeredBuild: defaults.string(forKey: Self.registeredBuildKey), build: build) {
            register()
        }
        refresh()
        if state == .blockedInSystemSettings {
            SecurityEventLog.record(.init(.loginItemDisabled, nil, ["reason": failure == nil ? "systemSettings" : "registrationFailed"]))
        }
    }

    /// The user can change it in System Settings at any time, so views refresh when shown.
    func refresh() {
        state = Self.state(isInstalled: isInstalled, isWanted: isWanted, status: SMAppService.mainApp.status)
    }

    /// Never privileged: it only tightens protection.
    func turnOn() {
        guard isInstalled else { return }
        defaults.set(true, forKey: Self.wantedKey)
        register()
        refresh()
        // Switched off in System Settings: only the user can allow it again, there.
        if state == .blockedInSystemSettings, failure == nil { openSystemSettings() }
    }

    /// Call only after the engine authorised `.disableLaunchAtLogin` (F-10.2).
    func turnOff() {
        defaults.set(false, forKey: Self.wantedKey)
        failure = nil
        do { try SMAppService.mainApp.unregister() } catch { failure = error.localizedDescription }
        refresh()
    }

    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }

    private func register() {
        failure = nil
        do {
            try SMAppService.mainApp.register()
        } catch {
            // Registering an item the user switched off throws as well; that is not a fault.
            if SMAppService.mainApp.status != .requiresApproval { failure = error.localizedDescription }
        }
        guard failure == nil else { return } // try again at the next launch
        defaults.set(build, forKey: Self.registeredBuildKey)
        if SMAppService.mainApp.status == .enabled { SecurityEventLog.record(.init(.loginItemEnabled)) }
    }
}
