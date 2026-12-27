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
            try install(Bundle.main.bundleURL, to: destination)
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

    /// Copies `source` to `destination`, moving a copy already there to the Bin.
    /// The new copy is complete before the old one moves: when macOS runs the installed app
    /// from its temporary place (App Translocation), `source` is a view of that same old copy.
    static func install(_ source: URL, to destination: URL, moveToBin: (URL) throws -> URL? = moveToBin) throws {
        let files = FileManager.default
        let folder = destination.deletingLastPathComponent()
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
        defer { try? files.removeItem(at: staging) }
        let staged = staging.appendingPathComponent(destination.lastPathComponent, isDirectory: true)
        try files.copyItem(at: source, to: staged)
        try clearQuarantine(staged)

        let old = files.fileExists(atPath: destination.path) ? try moveToBin(destination) : nil
        do {
            try files.moveItem(at: staged, to: destination)
        } catch {
            if let old { try? files.moveItem(at: old, to: destination) }
            throw error
        }
    }

    static func moveToBin(_ item: URL) throws -> URL? {
        var moved: NSURL?
        try FileManager.default.trashItem(at: item, resultingItemURL: &moved)
        return moved as URL?
    }

    /// A copy made from a downloaded disk image inherits its quarantine flag, and macOS would
    /// then run the installed app from a temporary read-only place at every launch. Only for our
    /// own copy: the user has already allowed this app and pressed Install.
    static func clearQuarantine(_ app: URL) throws {
        let inside = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for item in [app] + inside where removexattr(item.path, "com.apple.quarantine", XATTR_NOFOLLOW) != 0 && errno != ENOATTR {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EPERM)
        }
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
