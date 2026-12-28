import SwiftUI
import AppKit
import Combine

@main
struct CahVeilApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings { SettingsRootView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private let popover = NSPopover()
    private let updateDot = UpdateDotView()
    private var updateSubscription: AnyCancellable?

    @objc private func statusItemClicked() {
        guard let button = statusItem.button else { return }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            popover.performClose(nil)
            statusItem.menu = menu            // show the menu once, then go back to the panel
            button.performClick(nil)
            statusItem.menu = nil
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
    private let runtime = PolicyRuntime.shared
    private let store = ProtectionStore.shared

    /// Unit tests are hosted in the app. Never start protection there: it would act
    /// on the developer's real apps.
    private var isRunningTests: Bool { BuildFlags.isHostingUnitTests }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isRunningTests else { return }
        // Opened from the disk image: install into Applications and open that copy.
        if SelfInstaller.runIfNeeded() {
            quitAuthorised = true // nothing is protected yet
            NSApp.terminate(nil)
            return
        }
        // Menu-bar utility: no Dock icon.
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "lock.shield", accessibilityDescription: "CahVeil")
        statusItem.button?.toolTip = "CahVeil — Application Privacy"
        // Left click: the settings panel. Right click (or Control-click): the classic menu.
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        menu.delegate = self
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(rootView: MenuBarPanelView(
            onOpenSettings: { [weak self] in self?.popover.performClose(nil); self?.openSettings() },
            onQuit: { [weak self] in self?.popover.performClose(nil); self?.confirmQuit() },
            onRestartToUpdate: { [weak self] in self?.popover.performClose(nil); self?.runtime.request(.installUpdate) }))

        runtime.onQuitAuthorised = { [weak self] in self?.hideSelectedAppsAndQuit() }
        runtime.onUpdateAuthorised = { [weak self] in self?.installUpdate() }
        runtime.onResetAuthorised = { [weak self] in
            SettingsReset.eraseAndScheduleRestart()
            self?.historyErased = true
            self?.quitAuthorised = true
            NSApp.terminate(nil)
        }
        runtime.start()
        LoginItem.shared.start() // after the startup scan: locking comes first
        startUpdates() // before the welcome window records that it was shown
        showWelcomeIfFirstLaunch()
        #if DEBUG
        // Development aid for screenshots: CVL_OPEN_PANEL=1 opens the menu bar panel at launch.
        if ProcessInfo.processInfo.environment["CVL_OPEN_PANEL"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.statusItemClicked() }
        }
        #endif
    }

    /// Quitting from the Dock or with Cmd+Q goes through the same authenticated path.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if isRunningTests || quitAuthorised { return .terminateNow }
        // Refusing here would stop the whole log out, restart or shutdown (F-10.9).
        if let end = SessionEnd(quitEvent: NSAppleEventManager.shared().currentAppleEvent) {
            SecurityEventLog.record(.init(.quitForSessionEnd, nil, ["reason": end.rawValue]))
            store.hideSelectedRunningApplications { _ in } // hides at once; nothing waits for the check
            SessionEnd.scheduleReopen()
            return .terminateNow
        }
        confirmQuit()
        return .terminateCancel
    }

    private var quitAuthorised = false
    /// Reset erased the event history: write nothing more to it.
    private var historyErased = false

    /// Let queued security events (for example the authorised quit) reach the store.
    func applicationWillTerminate(_ notification: Notification) {
        guard !isRunningTests else { return }
        if !historyErased { runtime.recordCoversEndedByQuit() }
        SecurityEventStore.shared.flush()
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let status: String
        switch runtime.mode {
        case .active: status = runtime.degraded == nil ? "Protection is on" : "Protection is on (degraded)"
        case .paused(let until?): status = "Paused until \(until.formatted(date: .omitted, time: .shortened))"
        case .paused(nil): status = "Paused until next login"
        }
        let statusItem = NSMenuItem(title: status, action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        menu.addItem(statusItem)
        if runtime.inputGuardStatus == .running {
            let on = NSMenuItem(title: "Keyboard guard is on", action: nil, keyEquivalent: "")
            on.isEnabled = false
            menu.addItem(on)
        } else {
            menu.addItem(item(runtime.inputGuardStatus == .failed
                              ? "Keyboard guard stopped (reopen CahVeil to retry)"
                              : "Enable Full-Screen Protection…", #selector(enableInputGuard)))
        }
        menu.addItem(.separator())
        menu.addItem(item("Open CahVeil Settings…", #selector(openSettings), key: ","))
        menu.addItem(.separator())

        if case .paused = runtime.mode {
            menu.addItem(item("Resume Protection", #selector(resume)))
        } else {
            let pause = NSMenuItem(title: "Pause Protection", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            sub.addItem(item("For 15 Minutes", #selector(pause15)))
            sub.addItem(item("For 1 Hour", #selector(pause60)))
            sub.addItem(item("Until Next Login", #selector(pauseLogin)))
            pause.submenu = sub
            menu.addItem(pause)
        }
        menu.addItem(.separator())
        let hint = NSMenuItem(title: "Emergency: ⌃⌥⇧⌘U removes the lock screen", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)
        menu.addItem(item("Quit CahVeil…", #selector(confirmQuit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func enableInputGuard() { InputGuard.requestPermission() }
    @objc func openSettings() { SettingsWindowController.shared.show() }

    /// Opening CahVeil again while it runs (Finder, Spotlight, `open`): show Settings,
    /// so it never looks as if nothing happened.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !isRunningTests else { return false }
        openSettings()
        return false
    }

    /// What's New after an update, the daily look for a release, and the dot on the shield.
    private func startUpdates() {
        guard !BuildFlags.isSmokeTest else { return } // no extra window or network in the smoke test
        let existing = UserDefaults.standard.bool(forKey: WelcomeWindowController.shownKey) || !store.applications.isEmpty
        WhatsNewWindowController.shared.showIfUpdated(isExistingUser: existing) { [weak self] in
            self?.runtime.isLockCardUp ?? false
        }
        if let button = statusItem.button {
            updateDot.setFrameOrigin(NSPoint(x: button.bounds.maxX - 9,
                                             y: button.isFlipped ? 3 : button.bounds.maxY - 10))
            updateDot.autoresizingMask = [.minXMargin]
            updateDot.isHidden = true
            button.addSubview(updateDot)
        }
        UpdatePackage.deleteDownloads() // from an earlier run
        let updates = UpdateChecker.shared
        updateSubscription = updates.$available.combineLatest(updates.$automatic)
            .sink { [weak self] release, automatic in
                // With automatic updates off, a manual check shows its answer but no dot.
                let show = automatic && release != nil
                self?.updateDot.isHidden = !show
                self?.statusItem.button?.toolTip = show ? "CahVeil — update available" : "CahVeil — Application Privacy"
            }
        updates.start()
    }

    private func showWelcomeIfFirstLaunch() {
        let defaults = UserDefaults.standard
        guard WelcomeWindowController.shouldShow(alreadyShown: defaults.bool(forKey: WelcomeWindowController.shownKey),
                                                 protectedAppCount: store.applications.count) else { return }
        defaults.set(true, forKey: WelcomeWindowController.shownKey)
        WelcomeWindowController.shared.show { [weak self] in self?.openSettings() }
    }
    @objc private func resume() { runtime.request(.resume) }
    @objc private func pause15() { runtime.request(.pause(.minutes(15))) }
    @objc private func pause60() { runtime.request(.pause(.minutes(60))) }
    @objc private func pauseLogin() { runtime.request(.pause(.untilNextLogin)) }

    // MARK: Quit (privileged, F-04.1)

    @objc private func confirmQuit() {
        let selected = Set(store.applications.filter(\.isEnabled).map(\.bundleIdentifier))
        let runningNames = NSWorkspace.shared.runningApplications
            .filter { $0.bundleIdentifier.map(selected.contains) ?? false }
            .compactMap(\.localizedName)

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Keep all selected apps hidden?"
        alert.informativeText = (runningNames.isEmpty
            ? "Your selected applications are not currently running."
            : "CahVeil will hide these selected applications before quitting: \(runningNames.joined(separator: ", ")).")
            + " Quitting requires Touch ID or your password. To use an app without CahVeil, delist it in Settings instead."
        alert.addButton(withTitle: "Yes, Keep Hidden & Quit")
        alert.addButton(withTitle: "No, Stay Open")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        runtime.request(.quit)
    }

    private func hideSelectedAppsAndQuit() {
        hideSelectedApps { [weak self] hidden in
            guard hidden else { return }
            self?.quitAuthorised = true
            NSApp.terminate(nil)
        }
    }

    /// Restart to update (F-19.7): check and unpack the DMG, hide the selected apps, swap
    /// the app and open it again. Until the swap, any failure leaves this copy running.
    private func installUpdate() {
        let updates = UpdateChecker.shared
        guard let (release, dmg) = updates.beginInstall() else { return }
        let app = Bundle.main.bundleURL
        Task {
            do {
                let staged = try await Task.detached(priority: .userInitiated) {
                    try UpdatePackage.stage(dmg, version: release.version, replacing: app)
                }.value
                hideSelectedApps { [weak self] hidden in
                    guard hidden else {
                        UpdatePackage.discardStaged(staged)
                        return updates.installPostponed(dmg)
                    }
                    do {
                        try UpdatePackage.replace(app, with: staged)
                    } catch {
                        return updates.installFailed(.replace)
                    }
                    try? UpdatePackage.openAfterQuit(app)
                    self?.quitAuthorised = true
                    NSApp.terminate(nil)
                }
            } catch {
                updates.installFailed(error as? UpdateFailure ?? .contents)
            }
        }
    }

    private func hideSelectedApps(_ completion: @escaping (_ hidden: Bool) -> Void) {
        store.hideSelectedRunningApplications { failedToHide in
            guard failedToHide.isEmpty else {
                let failure = NSAlert()
                failure.alertStyle = .critical
                failure.messageText = "Some selected apps could not be hidden"
                failure.informativeText = "CahVeil will remain running to avoid leaving selected apps exposed. Check these apps and try again: \(failedToHide.joined(separator: ", "))."
                failure.addButton(withTitle: "OK")
                failure.runModal()
                return completion(false)
            }
            completion(true)
        }
    }
}
