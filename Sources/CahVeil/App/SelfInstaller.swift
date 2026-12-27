import AppKit

/// Opening CahVeil straight from its disk image installs it (B-25).
///
/// A copy that runs from a read-only volume (the mounted DMG) or from the path macOS
/// moves quarantined apps to (App Translocation) offers to copy itself to Applications,
/// opens the installed copy and quits. Nothing is protected yet at that point:
/// this runs before the policy runtime starts.
enum SelfInstaller {
    enum Plan: Equatable {
        case none
        /// Copy into this folder, replacing any older CahVeil there.
        case install(destinationFolder: URL)
    }

    /// Pure: decides from the facts, so it is unit-tested apart from the file system.
    static func plan(bundlePath: String, volumeIsReadOnly: Bool, systemApplicationsWritable: Bool,
                     homeDirectory: URL) -> Plan {
        let systemApps = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let userApps = homeDirectory.appendingPathComponent("Applications", isDirectory: true)
        let inApplications = isInApplications(bundlePath: bundlePath, homeDirectory: homeDirectory)
        let translocated = bundlePath.contains("/AppTranslocation/")
        guard !inApplications, volumeIsReadOnly || translocated else { return .none }
        // A standard user cannot write to /Applications without an admin password:
        // install for this user only, which needs no password.
        return .install(destinationFolder: systemApplicationsWritable ? systemApps : userApps)
    }

    /// Installed for everyone (/Applications) or for this user (~/Applications).
    static func isInApplications(bundlePath: String, homeDirectory: URL) -> Bool {
        ["/Applications", homeDirectory.appendingPathComponent("Applications").path]
            .contains { bundlePath.hasPrefix($0 + "/") }
    }

    static func currentPlan() -> Plan {
        let bundle = Bundle.main.bundleURL
        let readOnly = (try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) ?? false
        return plan(bundlePath: bundle.path, volumeIsReadOnly: readOnly ?? false,
                    systemApplicationsWritable: FileManager.default.isWritableFile(atPath: "/Applications"),
                    homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
    }

    /// Returns true when this copy should quit: it installed and opened the installed
    /// copy, or the user chose not to run from the disk image.
    @MainActor
    static func runIfNeeded() -> Bool {
        guard case .install(let folder) = currentPlan() else { return false }
        NSApp.activate(ignoringOtherApps: true)
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != getpid() }
        if !others.isEmpty {
            // Quitting the running copy needs Touch ID; never force it from here.
            alert("CahVeil is already running",
                  "Quit it from the lock-shield icon in the menu bar first (it asks for Touch ID or your password), then open CahVeil from the disk image again.")
            return true
        }
        let destination = folder.appendingPathComponent(Bundle.main.bundleURL.lastPathComponent)
        let where_ = folder.path == "/Applications" ? "Applications" : "Applications in your home folder"
        let ask = NSAlert()
        ask.messageText = "Install CahVeil?"
        ask.informativeText = "CahVeil will copy itself to \(where_) and open from there."
            + (FileManager.default.fileExists(atPath: destination.path) ? " The copy already there is moved to the Bin." : "")
        ask.addButton(withTitle: "Install")
        ask.addButton(withTitle: "Cancel")
        guard ask.runModal() == .alertFirstButtonReturn else { return true }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.trashItem(at: destination, resultingItemURL: nil)
            }
            try FileManager.default.copyItem(at: Bundle.main.bundleURL, to: destination)
        } catch {
            alert("CahVeil could not be installed",
                  "\(error.localizedDescription)\n\nYou can still drag CahVeil from this window into your Applications folder in Finder.")
            return true
        }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: destination, configuration: config) { _, error in
            if let error {
                DispatchQueue.main.async {
                    alert("CahVeil was installed but did not open", "Open it from \(destination.path). \(error.localizedDescription)")
                }
            }
        }
        return true
    }

    @MainActor
    private static func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: "OK")
        a.runModal()
    }
}
