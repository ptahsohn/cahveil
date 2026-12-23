import AppKit

/// Everything CahVeil keeps for a user, and how to erase it (Settings › Reset CahVeil,
/// and the README's reset commands). CahVeil stores nothing in the Keychain.
enum SettingsReset {
    /// Settings domains: CahVeil and the CahVaultLock name it migrates from.
    static let defaultsDomains = ["com.cahveil.app", "com.cahvaultlock.app"]
    /// Bundle identifiers whose privacy permissions are reset.
    static let permissionBundleIDs = ["com.cahveil.app", "com.cahvaultlock.app"]

    static var supportFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/CahVeil", isDirectory: true)
    }

    /// The shell commands run after CahVeil quits: reset permissions, then open CahVeil
    /// again so it starts as a first launch. Pure, so it is unit-tested.
    static func afterQuitScript(appPath: String) -> String {
        let quoted = "'" + appPath.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let tcc = permissionBundleIDs.map { "/usr/bin/tccutil reset All \($0) >/dev/null 2>&1" }.joined(separator: "; ")
        return "sleep 1; \(tcc); /usr/bin/open \(quoted)"
    }

    /// Erases settings and event history, schedules the permission reset and relaunch,
    /// and returns; the caller quits.
    @MainActor
    static func eraseAndScheduleRestart() {
        for domain in defaultsDomains {
            UserDefaults.standard.removePersistentDomain(forName: domain)
            CFPreferencesAppSynchronize(domain as CFString)
        }
        try? FileManager.default.removeItem(at: supportFolder)
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", afterQuitScript(appPath: Bundle.main.bundlePath)]
        try? shell.run() // keeps running after CahVeil quits
    }
}
