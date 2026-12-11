import AppKit
import SwiftUI
import LocalAuthentication
import LocalAuthenticationEmbeddedUI

/// Draws the lock screen (F-01). The locked app itself is hidden, so the lock card
/// is the only thing that has to appear; the privacy mode only decides what sits
/// behind it:
///   Minimal  – the card alone
///   Balanced – "Veil": the card over a frosted-glass veil on every display
///   Maximum  – the card over an opaque cover on every display
/// If the app cannot be hidden, the runtime escalates to the opaque cover (fail closed).
/// The engine decides when; this service only draws.
@MainActor
final class PrivacyShieldService {
    var onRetry: (() -> Void)?
    var onUsePassword: (() -> Void)?
    var onNotNow: (() -> Void)?

    private var backdrops: [NSPanel] = []
    private var card: LockCardPanel?
    private let model = LockCardModel()
    private var appearance: PrivacyMode = .balanced

    var isPresented: Bool { card != nil }

    /// Returns false if nothing could be drawn (no screens); the engine then fails closed.
    @discardableResult
    func present(appName: String, bundleIdentifier: String, appearance: PrivacyMode) -> Bool {
        dismiss()
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return false }
        self.appearance = appearance
        showBackdrops(appearance, on: screens)

        model.appName = appName
        model.appIcon = Self.icon(for: bundleIdentifier)
        model.status = .authenticating
        model.authContext = nil
        model.touchIDAvailable = AuthenticationService.canUseTouchID
        let host = NSScreen.main ?? screens[0]
        let card = LockCardPanel(model: model, centeredOn: host.visibleFrame,
                                 onRetry: { [weak self] in self?.onRetry?() },
                                 onUsePassword: { [weak self] in self?.onUsePassword?() },
                                 onNotNow: { [weak self] in self?.onNotNow?() })
        self.card = card
        focus()
        return true
    }

    /// Shows embedded Touch ID for this authentication context inside the card.
    func attach(_ context: LAContext?) {
        model.authContext = context
        model.contextID = UUID()
        focus()
    }

    func update(_ status: CardStatus) {
        model.status = status
        if status != .authenticating { model.authContext = nil }
    }

    /// Fail closed: cover every display opaquely, whatever the chosen mode.
    func escalateToFullCover() {
        guard isPresented, appearance != .maximum else { return }
        appearance = .maximum
        backdrops.forEach { $0.orderOut(nil) }
        showBackdrops(.maximum, on: NSScreen.screens)
        card?.orderFrontRegardless()
    }

    func focus() {
        guard let card else { return }
        NSApp.activate(ignoringOtherApps: true)
        card.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        card?.orderOut(nil)
        card = nil
        model.authContext = nil
        backdrops.forEach { $0.orderOut(nil) }
        backdrops = []
    }

    private func showBackdrops(_ appearance: PrivacyMode, on screens: [NSScreen]) {
        guard appearance != .minimal else { backdrops = []; return }
        backdrops = screens.map { screen in
            let panel = BackdropPanel(frame: screen.frame, appearance: appearance)
            panel.orderFrontRegardless()
            return panel
        }
    }

    private static func icon(for bundleIdentifier: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

// MARK: - Panels

private final class BackdropPanel: NSPanel {
    init(frame: CGRect, appearance: PrivacyMode) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = appearance == .maximum
        backgroundColor = appearance == .maximum ? NSColor(red: 0.03, green: 0.04, blue: 0.07, alpha: 1) : .clear
        if appearance == .balanced {
            // The veil: window-server blur of whatever is behind, with a cool tint.
            // NSVisualEffectView blurs in the window server, which is cheaper and
            // steadier across Space switches than a SwiftUI material.
            let veil = NSVisualEffectView(frame: CGRect(origin: .zero, size: frame.size))
            veil.material = .fullScreenUI
            veil.blendingMode = .behindWindow
            veil.state = .active
            veil.autoresizingMask = [.width, .height]
            let tint = NSView(frame: veil.bounds)
            tint.wantsLayer = true
            tint.layer?.backgroundColor = NSColor(red: 0.04, green: 0.09, blue: 0.16, alpha: 0.42).cgColor
            tint.autoresizingMask = [.width, .height]
            veil.addSubview(tint)
            contentView = veil
        }
        hasShadow = false
        ignoresMouseEvents = false          // swallow clicks so nothing underneath activates
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none           // no fade when switching Spaces
        sharingType = .none                 // keep out of screenshots and screen sharing (F-01.6)
        setFrame(frame, display: true)
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class LockCardModel: ObservableObject {
    @Published var appName = ""
    @Published var appIcon: NSImage?
    @Published var status: CardStatus = .authenticating
    @Published var authContext: LAContext?
    @Published var contextID = UUID()
    @Published var touchIDAvailable = true
}

private final class LockCardPanel: NSPanel {
    static let size = CGSize(width: 360, height: 450)

    init(model: LockCardModel, centeredOn screenFrame: CGRect,
         onRetry: @escaping () -> Void, onUsePassword: @escaping () -> Void, onNotNow: @escaping () -> Void) {
        let frame = CGRect(x: screenFrame.midX - Self.size.width / 2, y: screenFrame.midY - Self.size.height / 2,
                           width: Self.size.width, height: Self.size.height)
        // Not a non-activating panel: CahVeil must become the active app so the
        // keyboard and menu bar belong to it while the protected app is locked.
        super.init(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        sharingType = .none
        contentView = NSHostingView(rootView: LockCardView(model: model, onRetry: onRetry,
                                                           onUsePassword: onUsePassword, onNotNow: onNotNow))
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    // Escape must not dismiss the card (B-13): swallow cancelOperation.
    override func cancelOperation(_ sender: Any?) {}
}

private struct EmbeddedTouchIDView: NSViewRepresentable {
    let context: LAContext
    func makeNSView(context: Context) -> LAAuthenticationView {
        LAAuthenticationView(context: self.context, controlSize: .large)
    }
    func updateNSView(_ nsView: LAAuthenticationView, context: Context) {}
}

private struct LockCardView: View {
    @ObservedObject var model: LockCardModel
    let onRetry: () -> Void
    let onUsePassword: () -> Void
    let onNotNow: () -> Void

    private let accent = Color(red: 0.24, green: 0.78, blue: 0.95)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "eye.slash.fill").font(.system(size: 11, weight: .semibold))
                Text("CahVeil").font(.system(size: 12, weight: .semibold, design: .rounded)).tracking(1.2)
            }
            .foregroundStyle(accent.opacity(0.9))
            .padding(.top, 20)
            appBadge.padding(.top, 18)
            Text("\(model.appName) is locked")
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .padding(.top, 18)
            Text(statusText)
                .font(.system(size: 12.5))
                .foregroundStyle(statusColor)
                .multilineTextAlignment(.center)
                .frame(height: 34)
                .padding(.horizontal, 30)
                .padding(.top, 4)
            Spacer(minLength: 8)
            authArea.frame(height: 76)
            Spacer(minLength: 8)
            actions.padding(.bottom, 22)
        }
        .frame(width: LockCardPanel.size.width, height: LockCardPanel.size.height)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 30, style: .continuous).fill(.ultraThickMaterial)
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .fill(LinearGradient(colors: [accent.opacity(0.16), .clear], startPoint: .top, endPoint: .center))
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .stroke(LinearGradient(colors: [accent.opacity(0.55), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
    }

    private var appBadge: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let icon = model.appIcon {
                    Image(nsImage: icon).resizable().interpolation(.high)
                } else {
                    Image(systemName: "app.fill").resizable().foregroundStyle(.secondary)
                }
            }
            .frame(width: 76, height: 76)
            .blur(radius: 1.2)
            .opacity(0.9)
            Image(systemName: "lock.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Circle().fill(LinearGradient(colors: [accent, Color(red: 0.12, green: 0.42, blue: 0.95)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing)))
                .overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 1))
                .offset(x: 6, y: 6)
        }
        .shadow(color: accent.opacity(0.35), radius: 18)
    }

    @ViewBuilder
    private var authArea: some View {
        if model.status == .authenticating, let context = model.authContext {
            EmbeddedTouchIDView(context: context)
                .id(model.contextID)
                .frame(width: 64, height: 64)
        } else if model.status == .authenticating {
            ProgressView().controlSize(.small)
        } else {
            Button(action: onRetry) {
                Label(model.touchIDAvailable ? "Try Touch ID Again" : "Try Again",
                      systemImage: model.touchIDAvailable ? "touchid" : "key.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 220).padding(.vertical, 7)
            }
            .buttonStyle(.borderedProminent).tint(accent)
            .keyboardShortcut(.defaultAction)
        }
    }

    private var actions: some View {
        HStack(spacing: 18) {
            Button("Use Password", action: onUsePassword)
                .buttonStyle(.borderless)
                .disabled(model.status == .authenticating && model.authContext == nil)
            Text("·").foregroundStyle(.tertiary)
            Button("Not Now", action: onNotNow)
                .buttonStyle(.borderless)
        }
        .font(.system(size: 12.5, weight: .medium))
        .foregroundStyle(.secondary)
    }

    private var statusText: String {
        switch model.status {
        case .authenticating:
            if model.authContext != nil { return "Touch the Touch ID sensor to unlock" }
            return "Waiting for your password…"
        case .failed(let attempts):
            return attempts == 1 ? "That didn't match. Try again." : "That didn't match (\(attempts) attempts)."
        case .cancelled:
            return "Unlock cancelled. The app stays hidden until you unlock it."
        }
    }

    private var statusColor: Color {
        if case .failed = model.status { return Color(red: 1, green: 0.42, blue: 0.42) }
        return .secondary
    }
}
