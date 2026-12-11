import SwiftUI
import AppKit

struct SettingsRootView: View {
    @ObservedObject private var store = ProtectionStore.shared
    @State private var discovered: [NSRunningApplication] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Image(systemName: "lock.shield.fill").font(.system(size: 28)).foregroundStyle(.cyan)
                VStack(alignment: .leading) {
                    Text("CahVaultLock").font(.title2.bold())
                    Text("Adaptive application privacy").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Protection", isOn: $store.isProtectionEnabled).toggleStyle(.switch)
            }
            Divider()
            Text("Protected applications").font(.headline)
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
                                Button(role: .destructive) { store.remove(app) } label: {
                                    Label("Delist", systemImage: "minus.circle")
                                }
                                .buttonStyle(.borderless)
                                .help("Remove this app from CahVaultLock protection")
                            }
                            Picker("Privacy", selection: Binding(
                                get: { app.privacyMode },
                                set: { value in
                                    guard let index = store.applications.firstIndex(where: { $0.id == app.id }) else { return }
                                    store.applications[index].privacyMode = value
                                })) {
                                ForEach(PrivacyMode.allCases) { mode in Text(mode.title).tag(mode) }
                            }.pickerStyle(.segmented)
                            Text(app.privacyMode.subtitle).font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 5)
                    }
                }.frame(minHeight: 120)
            }
            HStack {
                Button("Refresh running apps") { refreshApps() }
                Spacer()
                Menu("Add running app") {
                    ForEach(discovered, id: \.processIdentifier) { app in
                        Button(app.localizedName ?? app.bundleIdentifier ?? "Application") { store.add(app) }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Label("Menu-bar app", systemImage: "menubar.rectangle").font(.subheadline.weight(.semibold))
                Text("CahVaultLock stays in the macOS menu bar. Use its menu to open Settings, pause protection or quit.")
                Text("When quitting, CahVaultLock asks whether to keep all selected apps hidden. Choose Yes to hide them and quit; choose No to cancel quitting. To use an app normally without CahVaultLock, delist it here first.")
                Text("Authentication currently uses Touch ID with your Mac login password as fallback. A separate CahVaultLock master password is planned for a later milestone.")
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(22).frame(width: 620, height: 560)
        .onAppear(perform: refreshApps)
    }
    private func refreshApps() {
        discovered = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier
        }.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }
}

final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?
    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsRootView())
            let created = NSWindow(contentViewController: hosting)
            created.title = "CahVaultLock Settings"
            created.titlebarAppearsTransparent = true
            created.isMovableByWindowBackground = true
            created.setContentSize(NSSize(width: 620, height: 560))
            created.center()
            created.isReleasedWhenClosed = false
            window = created
        }
        window?.makeKeyAndOrderFront(nil)
    }
}
