import SwiftUI
import AppKit

/// The panel that opens from the CahVeil menu bar icon. Same rules as the Settings
/// window: adding an app is always allowed; anything that loosens protection
/// (relock, privacy mode, delist, pause, quit) needs Touch ID or the password.
struct MenuBarPanelView: View {
    @ObservedObject private var store = ProtectionStore.shared
    @ObservedObject private var runtime = PolicyRuntime.shared
    @State private var discovered: [NSRunningApplication] = []
    var onOpenSettings: () -> Void = {}
    var onQuit: () -> Void = {}
    var onRestartToUpdate: () -> Void = {}

    private let accent = Color(red: 0.24, green: 0.78, blue: 0.95)
    private var unlocked: Bool { runtime.settingsUnlockedUntil != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            InputGuardStatusRow(compact: true)
            UpdateRow(onRestart: onRestartToUpdate)
            Divider()
            HStack {
                Text("Protected apps").font(.subheadline.weight(.semibold))
                Spacer()
                Menu {
                    ForEach(discovered, id: \.processIdentifier) { app in
                        Button(app.localizedName ?? app.bundleIdentifier ?? "Application") { store.add(app) }
                    }
                } label: { Label("Add", systemImage: "plus") }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            appList
            Divider()
            settingsLockRow
            HStack {
                Button("All Settings…", action: onOpenSettings).buttonStyle(.borderless)
                Spacer()
                Button("Quit CahVeil…", action: onQuit).buttonStyle(.borderless)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 340)
        .onAppear(perform: refreshApps)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "eye.slash.circle.fill")
                .font(.system(size: 26))
                .foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("CahVeil").font(.headline)
                Text(modeText).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if case .paused = runtime.mode {
                Button("Resume") { runtime.request(.resume) }
            } else {
                Menu("Pause") {
                    Button("For 15 Minutes") { runtime.request(.pause(.minutes(15))) }
                    Button("For 1 Hour") { runtime.request(.pause(.minutes(60))) }
                    Button("Until Next Login") { runtime.request(.pause(.untilNextLogin)) }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
    }

    @ViewBuilder
    private var appList: some View {
        if store.applications.isEmpty {
            Text("No protected apps yet. Use Add to protect an open app.")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 50)
        } else if store.applications.count <= 2 {
            appRows
        } else {
            // A fixed height: a flexible one is squeezed to a sliver, instead of the panel
            // growing, when a row above it appears (the update row, for example).
            ScrollView { appRows }.frame(height: 240)
        }
    }

    private var appRows: some View {
        VStack(spacing: 6) {
            ForEach(store.applications) { app in row(app) }
        }
    }

    private func row(_ app: ProtectedApplication) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                appIcon(app.bundleIdentifier)
                Text(app.displayName).font(.callout.weight(.medium)).lineLimit(1)
                Spacer()
                Button { runtime.request(.delist(bundleIdentifier: app.bundleIdentifier)) } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("Stop protecting this app (needs Touch ID or your password)")
            }
            HStack(spacing: 10) {
                Picker("", selection: Binding(
                    get: { app.privacyMode },
                    set: { value in store.update(app.bundleIdentifier) { $0.privacyMode = value } })) {
                    ForEach(PrivacyMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                Spacer()
                Text("Relock").font(.caption).foregroundStyle(.secondary).fixedSize()
                Toggle("", isOn: Binding(
                    get: { app.relockOnSwitch },
                    set: { value in store.update(app.bundleIdentifier) { $0.relockOnSwitch = value } }))
                    .labelsHidden()
                    .toggleStyle(.switch).controlSize(.mini)
                    .help("Lock again when you switch away from the app")
            }
            .disabled(!unlocked)
        }
        .padding(10)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    private var settingsLockRow: some View {
        HStack(spacing: 8) {
            Image(systemName: unlocked ? "lock.open.fill" : "lock.fill")
                .foregroundStyle(unlocked ? .orange : .secondary)
            if let until = runtime.settingsUnlockedUntil {
                Text("Unlocked until \(until.formatted(date: .omitted, time: .shortened))").font(.caption)
                Spacer()
                Button("Lock") { runtime.endSettingsSession() }.controlSize(.small)
            } else {
                Text("Changes need Touch ID or your password").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Unlock…") { runtime.request(.editSettings) }.controlSize(.small)
            }
        }
    }

    private func appIcon(_ bundleIdentifier: String) -> some View {
        let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
        return Group {
            if let icon { Image(nsImage: icon).resizable() } else { Image(systemName: "app.fill").resizable() }
        }
        .frame(width: 28, height: 28)
    }

    private var modeText: String {
        switch runtime.mode {
        case .active: runtime.degraded == nil ? "Protection is on" : "Protection is on (degraded)"
        case .paused(let until?): "Paused until \(until.formatted(date: .omitted, time: .shortened))"
        case .paused(nil): "Paused until next login"
        }
    }

    private func refreshApps() {
        let listed = Set(store.applications.map(\.bundleIdentifier))
        discovered = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular
                && $0.bundleIdentifier != Bundle.main.bundleIdentifier
                && !NonLockableApps.contains($0.bundleIdentifier ?? "")
                && !listed.contains($0.bundleIdentifier ?? "")
        }.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }
}

/// Shows whether the keyboard guard (F-01.9) is on, and how to turn it on.
/// macOS 27.3 moved this permission to Privacy & Security > System & App Protection
/// Override; older macOS calls it Accessibility.
struct InputGuardStatusRow: View {
    @ObservedObject private var runtime = PolicyRuntime.shared
    var compact = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption.weight(.semibold))
                if runtime.inputGuardStatus != .running {
                    Text(detail).font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if runtime.inputGuardStatus == .needsPermission || runtime.inputGuardStatus == .off {
                Button("Set Up…") { InputGuard.requestPermission() }.controlSize(.small)
            }
        }
        .padding(compact ? 8 : 10)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private var title: String {
        switch runtime.inputGuardStatus {
        case .running: "Keyboard guard is on: locked apps get no typing or clicks"
        case .failed: "Keyboard guard stopped"
        case .needsPermission, .off: "Keyboard guard is off"
        }
    }

    private var detail: String {
        if runtime.inputGuardStatus == .failed {
            return "macOS turned it off. Quit and reopen CahVeil to try again."
        }
        return InputGuard.setupInstructions
    }

    private var icon: String {
        runtime.inputGuardStatus == .running ? "keyboard.fill" : "keyboard.badge.exclamationmark"
    }

    private var color: Color { runtime.inputGuardStatus == .running ? .green : .orange }
}
