import AppKit
import SwiftUI

/// "Open at login" in Settings (F-10.2). Turning it off asks for Touch ID or the password.
struct LoginItemRow: View {
    @ObservedObject private var login = LoginItem.shared

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Open at login", isOn: Binding(
                    get: { login.state == .on },
                    set: { on in
                        if on { login.turnOn() } else { PolicyRuntime.shared.request(.disableLaunchAtLogin) }
                    }))
                    .toggleStyle(.switch).controlSize(.small)
                    .disabled(login.state == .notInstalled)
                Text(explanation).font(.caption)
                    .foregroundStyle(login.state == .blockedInSystemSettings ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if login.state == .blockedInSystemSettings {
                Button("Open Login Items…") { login.openSystemSettings() }
            }
        }
        .onAppear { login.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in login.refresh() }
    }

    private var explanation: String {
        if let failure = login.failure { return "macOS could not change this: \(failure)" }
        switch login.state {
        case .on: return "Your protected apps are locked again each time you log in. Turning this off needs Touch ID or your password."
        case .off: return "After a restart, your apps stay unlocked until you open CahVeil yourself."
        case .blockedInSystemSettings: return "Switched off in System Settings. After a restart, your apps stay unlocked until you open CahVeil yourself."
        case .notInstalled: return "Available once CahVeil is in your Applications folder."
        }
    }
}
