import SwiftUI
import AppKit

struct SettingsRootView: View {
    @ObservedObject private var store = ProtectionStore.shared
    @ObservedObject private var runtime = PolicyRuntime.shared
    @State private var discovered: [NSRunningApplication] = []

    private var unlocked: Bool { runtime.settingsUnlockedUntil != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            lockBanner
            InputGuardStatusRow()
            Divider()
            HStack {
                Text("Protected applications").font(.headline)
                Spacer()
                Picker("Lock when idle for", selection: Binding(
                    get: { store.idleTimeout },
                    set: { store.setIdleTimeout($0) })) {
                    ForEach(IdleTimeout.allCases) { timeout in Text(timeout.title).tag(timeout) }
                }
                .fixedSize()
                .disabled(!unlocked)
                .help("Unlocked apps lock again when nobody has used the keyboard, mouse or trackpad for this long")
            }
            appList
            HStack {
                Button("Refresh running apps") { refreshApps() }
                Spacer()
                Menu("Add running app") {
                    ForEach(discovered, id: \.processIdentifier) { app in
                        Button(app.localizedName ?? app.bundleIdentifier ?? "Application") { store.add(app) }
                    }
                }
                .frame(width: 180)
            }
            Divider()
            LoginItemRow()
            UpdateSettingsView()
            Divider()
            footer
        }
        .padding(22)
        .frame(minWidth: 620, idealWidth: 620, minHeight: 770, idealHeight: 810)
        .onAppear(perform: refreshApps)
    }

    private var header: some View {
        HStack {
            Image(systemName: "lock.shield.fill").font(.system(size: 28)).foregroundStyle(.cyan)
            VStack(alignment: .leading) {
                Text("CahVeil").font(.title2.bold())
                Text(modeText).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if case .paused = runtime.mode {
                Button("Resume Protection") { runtime.request(.resume) }
            } else {
                Menu("Pause…") {
                    Button("For 15 Minutes") { runtime.request(.pause(.minutes(15))) }
                    Button("For 1 Hour") { runtime.request(.pause(.minutes(60))) }
                    Button("Until Next Login") { runtime.request(.pause(.untilNextLogin)) }
                }
                .frame(width: 110)
            }
        }
    }

    private var lockBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: unlocked ? "lock.open.fill" : "lock.fill")
                .foregroundStyle(unlocked ? .orange : .secondary)
            if let until = runtime.settingsUnlockedUntil {
                Text("Settings unlocked until \(until.formatted(date: .omitted, time: .shortened)).")
                Spacer()
                Button("Lock Settings") { runtime.endSettingsSession() }
            } else {
                Text("Settings are locked. Adding apps is always allowed; loosening protection needs Touch ID or your password.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Unlock Settings…") { runtime.request(.editSettings) }
            }
        }
        .font(.callout)
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private var appList: some View {
        if store.applications.isEmpty {
            // ContentUnavailableView is macOS 14+; the app targets macOS 13.
            VStack(spacing: 8) {
                Image(systemName: "lock.open").font(.system(size: 30)).foregroundStyle(.secondary)
                Text("No protected apps yet").font(.headline)
                Text("Add an open application to start protecting it.").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 150)
        } else {
            List {
                ForEach(store.applications) { app in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(app.displayName).fontWeight(.medium)
                            Spacer()
                            Toggle("Relock when switching away", isOn: Binding(
                                get: { app.relockOnSwitch },
                                set: { value in store.update(app.bundleIdentifier) { $0.relockOnSwitch = value } }))
                                .toggleStyle(.checkbox)
                                .disabled(!unlocked)
                            Button(role: .destructive) { runtime.request(.delist(bundleIdentifier: app.bundleIdentifier)) } label: {
                                Label("Delist", systemImage: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove this app from CahVeil protection (requires authentication)")
                        }
                        Picker("Privacy", selection: Binding(
                            get: { app.privacyMode },
                            set: { value in store.update(app.bundleIdentifier) { $0.privacyMode = value } })) {
                            ForEach(PrivacyMode.allCases) { mode in Text(mode.title).tag(mode) }
                        }
                        .pickerStyle(.segmented)
                        .disabled(!unlocked)
                        Text(app.privacyMode.subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                    .listRowSeparator(.hidden)
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .frame(minHeight: 180, maxHeight: .infinity)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("How locking works", systemImage: "info.circle").font(.subheadline.weight(.semibold))
            Text("A locked app stays hidden and only the CahVeil card shows until you unlock it with Touch ID or your Mac password. With the keyboard guard on, typing and clicks never reach a locked app.")
            Text("Unlocked apps also lock when the Mac sleeps, locks its screen, starts the screen saver or switches user.")
            Text("Emergency: Control-Option-Shift-Command-U removes the lock screen. Your apps stay hidden and locked.")
            Text("Quitting, pausing and delisting all require authentication. Finder, System Settings, Terminal and Activity Monitor can never be locked.")
            HStack {
                Text("Reset erases your protected apps, settings, event history and CahVeil's permissions, then restarts CahVeil as new.")
                Spacer()
                Button("Reset CahVeil…", role: .destructive) { confirmReset() }.controlSize(.small)
            }
            .padding(.top, 4)
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    private func confirmReset() {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Reset CahVeil?"
        alert.informativeText = "This erases your protected apps, all settings, the event history and CahVeil's permissions, and cannot be undone. Your protected apps will no longer be locked. You will need Touch ID or your password."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        runtime.request(.reset)
    }

    private var modeText: String {
        switch runtime.mode {
        case .active: runtime.degraded == nil ? "Protection is on" : "Protection is on, but the lock screen could not be shown"
        case .paused(let until?): "Paused until \(until.formatted(date: .omitted, time: .shortened))"
        case .paused(nil): "Paused until next login"
        }
    }

    private func refreshApps() {
        discovered = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular
                && $0.bundleIdentifier != Bundle.main.bundleIdentifier
                && !NonLockableApps.contains($0.bundleIdentifier ?? "")
        }.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }
}

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsRootView())
            let created = NSWindow(contentViewController: hosting)
            created.title = "CahVeil Settings"
            created.titlebarAppearsTransparent = true
            created.isMovableByWindowBackground = true
            created.styleMask.insert(.resizable)
            created.setContentSize(NSSize(width: 620, height: 810))
            created.center()
            created.isReleasedWhenClosed = false
            created.delegate = self
            window = created
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Closing the window ends the settings session (F-04.2).
    func windowWillClose(_ notification: Notification) {
        PolicyRuntime.shared.endSettingsSession()
    }
}
