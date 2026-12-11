import AppKit
import SwiftUI

/// Shows the lock curtain (F-01): one panel per display above everything but the
/// lock card, with CahVaultLock taking key focus so keystrokes cannot reach the
/// protected app. The engine decides when; this service only draws.
@MainActor
final class PrivacyShieldService {
    var onUnlock: (() -> Void)?
    var onCancel: (() -> Void)?

    private var curtains: [NSPanel] = []
    private var card: LockCardPanel?
    private let model = LockCardModel()

    var isPresented: Bool { card != nil }

    /// Returns false if nothing could be drawn (no screens); the engine then fails closed.
    @discardableResult
    func present(appName: String, appearance: PrivacyMode) -> Bool {
        dismiss()
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return false }

        curtains = screens.map { screen in
            let panel = CurtainPanel(frame: screen.frame, appearance: appearance)
            panel.orderFrontRegardless()
            return panel
        }

        model.appName = appName
        model.status = .authenticating
        let host = NSScreen.main ?? screens[0]
        let card = LockCardPanel(model: model, centeredOn: host.frame,
                                 onUnlock: { [weak self] in self?.onUnlock?() },
                                 onCancel: { [weak self] in self?.onCancel?() })
        self.card = card
        NSApp.activate(ignoringOtherApps: true)
        card.makeKeyAndOrderFront(nil)
        return true
    }

    func update(_ status: CardStatus) {
        model.status = status
        if let card { NSApp.activate(ignoringOtherApps: true); card.makeKeyAndOrderFront(nil) }
    }

    func focus() {
        guard let card else { return }
        NSApp.activate(ignoringOtherApps: true)
        card.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        card?.orderOut(nil)
        card = nil
        curtains.forEach { $0.orderOut(nil) }
        curtains = []
    }
}

// MARK: - Panels

private final class CurtainPanel: NSPanel {
    init(frame: CGRect, appearance: PrivacyMode) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false          // swallow clicks so nothing underneath activates
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        sharingType = .none                 // keep out of screenshots and screen sharing (F-01.6)
        contentView = NSHostingView(rootView: CurtainView(appearance: appearance))
        setFrame(frame, display: true)
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct CurtainView: View {
    let appearance: PrivacyMode
    var body: some View {
        Group {
            switch appearance {
            case .minimal:
                Color.black.opacity(0.45)
            case .balanced:
                Rectangle().fill(.ultraThinMaterial).overlay(Color.black.opacity(0.35))
            case .maximum:
                Color(red: 0.035, green: 0.045, blue: 0.07)
            }
        }
        .ignoresSafeArea()
    }
}

@MainActor
final class LockCardModel: ObservableObject {
    @Published var appName = ""
    @Published var status: CardStatus = .authenticating
}

private final class LockCardPanel: NSPanel {
    init(model: LockCardModel, centeredOn screenFrame: CGRect, onUnlock: @escaping () -> Void, onCancel: @escaping () -> Void) {
        let size = CGSize(width: 400, height: 300)
        let frame = CGRect(x: screenFrame.midX - size.width / 2, y: screenFrame.midY - size.height / 2,
                           width: size.width, height: size.height)
        // Not a non-activating panel: CahVaultLock must become the active app so the
        // keyboard and menu bar belong to it while the protected app is locked.
        super.init(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        sharingType = .none
        contentView = NSHostingView(rootView: LockCardView(model: model, onUnlock: onUnlock, onCancel: onCancel))
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private struct LockCardView: View {
    @ObservedObject var model: LockCardModel
    let onUnlock: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 36, weight: .medium))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.cyan, .white.opacity(0.8))
            Text("CahVaultLock").font(.system(size: 22, weight: .semibold, design: .rounded))
            Text("\(model.appName) is locked").font(.system(size: 13)).foregroundStyle(.secondary)
            Text(statusText).font(.system(size: 12)).foregroundStyle(statusColor).frame(height: 16)
            Button(action: onUnlock) {
                Label("Unlock with Touch ID or Password", systemImage: "touchid")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent).tint(.cyan)
            .disabled(model.status == .authenticating)
            .keyboardShortcut(.defaultAction)
            Button("Not now", action: onCancel)
                .buttonStyle(.borderless)
                .keyboardShortcut(.cancelAction)
            Text("The app stays hidden and locked until you unlock it.")
                .font(.system(size: 10)).foregroundStyle(.tertiary)
        }
        .padding(24)
        .frame(width: 400, height: 300)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.14), lineWidth: 1))
    }

    private var statusText: String {
        switch model.status {
        case .authenticating: "Waiting for Touch ID or password…"
        case .failed(let attempts): attempts == 1 ? "Authentication failed. Try again." : "Authentication failed \(attempts) times."
        case .cancelled: "Authentication cancelled."
        }
    }

    private var statusColor: Color {
        if case .failed = model.status { return .red }
        return .secondary
    }
}
