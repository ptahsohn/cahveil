import AppKit
import SwiftUI

/// First launch (no protected apps, never welcomed): CahVeil has no Dock icon or
/// window, so say where it lives and walk through setup (B-24).
struct WelcomeView: View {
    let onChooseApps: () -> Void
    let onDone: () -> Void
    @State private var permitted = InputGuard.isPermitted
    private let accent = Color(red: 0.24, green: 0.78, blue: 0.95)
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield.fill").font(.system(size: 34)).foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Welcome to CahVeil").font(.system(size: 20, weight: .semibold, design: .rounded))
                    Text("Locks the apps you choose behind Touch ID or your password.")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
            }
            step(1, "Find CahVeil in the menu bar",
                 Text("It has no Dock icon. Look for the shield ") + Text(Image(systemName: "lock.shield"))
                    + Text(" at the top right of the screen. Click it for settings; right-click for the menu. If you cannot see it, check System Settings › Menu Bar, or quit an app whose icon is crowding it."))
            step(2, "Turn on keyboard protection",
                 Text(permitted ? "On. Locked apps cannot receive keystrokes." : InputGuard.setupInstructions)) {
                if !permitted { Button("Open Privacy & Security") { InputGuard.requestPermission() } }
            }
            step(3, "Choose the apps to lock", Text("Adding an app needs no password; removing one or pausing protection does.")) {
                Button("Choose Apps…", action: onChooseApps)
            }
            HStack {
                Text("Emergency: ⌃⌥⇧⌘U removes CahVeil's covers. Apps stay locked.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: onDone).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
        .onReceive(timer) { _ in permitted = InputGuard.isPermitted }
    }

    private func step(_ n: Int, _ title: String, _ text: Text,
                      @ViewBuilder action: () -> some View = { EmptyView() }) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.system(size: 13, weight: .bold, design: .rounded))
                .frame(width: 24, height: 24).background(Circle().fill(accent.opacity(0.2)))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .semibold))
                text.font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                action()
            }
        }
    }
}

@MainActor
final class WelcomeWindowController {
    static let shared = WelcomeWindowController()
    static let shownKey = "cahveil.welcomeShown"
    private var window: NSWindow?

    /// Pure rule: welcome once, and never someone who already protects apps.
    nonisolated static func shouldShow(alreadyShown: Bool, protectedAppCount: Int) -> Bool {
        !alreadyShown && protectedAppCount == 0
    }

    func show(onChooseApps: @escaping () -> Void) {
        if window == nil {
            let view = WelcomeView(onChooseApps: onChooseApps, onDone: { [weak self] in self?.window?.close() })
            let created = NSWindow(contentViewController: NSHostingController(rootView: view))
            created.title = "Welcome to CahVeil"
            created.styleMask.remove(.resizable)
            created.isReleasedWhenClosed = false
            created.center()
            window = created
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
