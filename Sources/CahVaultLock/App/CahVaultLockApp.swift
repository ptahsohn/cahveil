import SwiftUI
import AppKit

@main
struct CahVaultLockApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings { SettingsRootView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var pauseMenuItem: NSMenuItem!
    private let coordinator = ProtectionCoordinator.shared
    private let store = ProtectionStore.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        // CahVaultLock is a menu-bar utility: it should not occupy the Dock.
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "lock.shield", accessibilityDescription: "CahVaultLock")
        statusItem.button?.toolTip = "CahVaultLock — Application Privacy"

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Open CahVaultLock Settings…", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(.separator())
        pauseMenuItem = NSMenuItem(title: "Pause Protection", action: #selector(toggleProtection), keyEquivalent: "")
        menu.addItem(pauseMenuItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit CahVaultLock…", action: #selector(confirmQuit), keyEquivalent: "q"))
        menu.items.forEach { $0.target = self }
        statusItem.menu = menu

        coordinator.start()
        updatePauseMenuTitle()
    }

    @objc private func openSettings() {
        SettingsWindowController.shared.show()
    }

    @objc private func toggleProtection() {
        coordinator.isProtectionEnabled.toggle()
        updatePauseMenuTitle()
    }

    private func updatePauseMenuTitle() {
        pauseMenuItem?.title = coordinator.isProtectionEnabled ? "Pause Protection" : "Resume Protection"
    }

    @objc private func confirmQuit() {
        let selectedApps = store.applications.filter { $0.isEnabled }
        let runningNames = NSWorkspace.shared.runningApplications
            .filter { app in
                guard let bundleID = app.bundleIdentifier else { return false }
                return selectedApps.contains(where: { $0.bundleIdentifier == bundleID })
            }
            .compactMap(\.localizedName)

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Keep all selected apps hidden?"
        alert.informativeText = runningNames.isEmpty
            ? "CahVaultLock will quit. Your selected applications are not currently running."
            : "CahVaultLock will hide these selected applications before quitting: \(runningNames.joined(separator: ", ")). To use an app without CahVaultLock protection, delist it in Settings first."
        alert.addButton(withTitle: "Yes, Keep Hidden & Quit")
        alert.addButton(withTitle: "No, Stay Open")

        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let failedToHide = store.hideSelectedRunningApplications()
        guard failedToHide.isEmpty else {
            let failure = NSAlert()
            failure.alertStyle = .critical
            failure.messageText = "Some selected apps could not be hidden"
            failure.informativeText = "CahVaultLock will remain running to avoid leaving selected apps exposed. Check these apps and try again: \(failedToHide.joined(separator: ", "))."
            failure.addButton(withTitle: "OK")
            failure.runModal()
            return
        }

        NSApp.terminate(nil)
    }
}
