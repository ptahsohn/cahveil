import AppKit
import SwiftUI
import LocalAuthentication
import LocalAuthenticationEmbeddedUI

/// Draws the lock screen (F-01). The locked app itself is always hidden, so its
/// content never reaches the screen, Mission Control or App Exposé. All that shows
/// is the CahVeil unlock card; the app comes back only after Touch ID or the password.
///   Card only – the card alone, centred where the app's main window was
///   Blackout  – the card plus an opaque cover on every display
/// If the app cannot be hidden, the runtime escalates to Blackout (fail closed).
///
/// Window levels keep system dialogs usable: the card at the pop-up level (101),
/// Blackout just under it at 100 (above the Dock and menu bar). The macOS Touch ID / password dialog sits at 1000, so it always
/// appears above CahVeil. The card and cover belong to the Space they were shown on:
/// swiping to another Space or the desktop closes them (the app stays hidden and locked,
/// and the keyboard guard stays on); opening the app again brings the card back there.
/// The engine decides when; this service only draws.
@MainActor
final class PrivacyShieldService {
    var onRetry: (() -> Void)?
    var onUsePassword: (() -> Void)?
    var onNotNow: (() -> Void)?

    private var backdrops: [NSPanel] = []
    private var card: LockCardPanel?
    private let model = LockCardModel()
    private var appearance: PrivacyMode = .minimal

    var isPresented: Bool { card != nil }
    var isFullCover: Bool { isPresented && appearance == .maximum }
    /// True when the cover was added only because the app would not hide (fail closed),
    /// not because the user chose Blackout. Only such a cover may be taken away again.
    private(set) var isFallbackCover = false
    /// False once the user has swiped to another Space: the card stays behind on its own.
    var isCardOnActiveSpace: Bool { card?.isOnActiveSpace ?? false }

    /// Returns false if nothing could be drawn (no screens); the engine then fails closed.
    @discardableResult
    func present(appName: String, bundleIdentifier: String, appearance: PrivacyMode, windowFrames: [CGRect]) -> Bool {
        dismiss()
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return false }
        self.appearance = appearance
        isFallbackCover = false
        switch appearance {
        case .minimal: break
        case .maximum: showBlackout(on: screens)
        }

        model.appName = appName
        model.appIcon = Self.icon(for: bundleIdentifier)
        model.status = .authenticating
        model.authContext = nil
        model.touchIDAvailable = AuthenticationService.canUseTouchID
        let card = LockCardPanel(model: model, centeredOn: Self.cardAnchor(windowFrames, screens),
                                 onRetry: { [weak self] in self?.onRetry?() },
                                 onUsePassword: { [weak self] in self?.onUsePassword?() },
                                 onNotNow: { [weak self] in self?.onNotNow?() })
        // macOS cancels embedded Touch ID when the card loses key focus (for example when
        // hiding the app hands focus to Safari). Whenever the card is key again, restart it.
        card.onBecameKey = { [weak self] in
            guard let self, self.model.status == .cancelled else { return }
            self.onRetry?()
        }
        self.card = card
        focus()
        return true
    }

    /// Shows embedded Touch ID for this context inside the card. This must happen
    /// synchronously, before `evaluatePolicy` starts: if the view is not in a visible
    /// window yet, macOS shows its own dialog instead (the doubled prompt).
    func attach(_ context: LAContext?) {
        model.authContext = context
        card?.setAuthenticationContext(context)
        if context != nil {
            raiseCard()
            focus()
        } else {
            // The macOS password dialog is about to appear: drop the card to a normal
            // window level and send it back, so the dialog is unmistakably on top.
            card?.level = .normal
            card?.orderBack(nil)
        }
    }

    func update(_ status: CardStatus) {
        model.status = status
        raiseCard()
        if status != .authenticating {
            model.authContext = nil
            card?.setAuthenticationContext(nil)
        }
    }

    /// Opening an app from a full-screen Space makes macOS switch Spaces, and hiding it
    /// may switch back. While that settles the card shows on every Space; afterwards it
    /// stays on the Space the user ended up on.
    private func settleOnCurrentSpace(_ card: NSPanel) {
        shownAt = Date()
        card.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.spaceSettleTime) { [weak self, weak card] in
            guard let self, let card, card === self.card,
                  Date().timeIntervalSince(self.shownAt ?? .distantPast) >= Self.spaceSettleTime - 0.05 else { return }
            card.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        }
    }

    static let spaceSettleTime: TimeInterval = 1.5
    /// When the card was last shown or brought back; Space changes before it settles are macOS's own.
    private(set) var shownAt: Date?

    private func raiseCard() {
        guard let card, card.level != .popUpMenu else { return }
        card.level = .popUpMenu
        card.orderFrontRegardless()
    }

    /// Displays a fallback cover is limited to (frames), nil for every display.
    private var fallbackCoverFrames: [CGRect]?

    /// Fail closed: cover opaquely, whatever the chosen mode, the displays the locked
    /// app is showing on (every display when that is not known). A display the app is
    /// not on stays clear, so the user can keep working there.
    func escalateToFullCover(on screens: [NSScreen] = []) {
        guard isPresented, appearance != .maximum else { return }
        appearance = .maximum
        isFallbackCover = true
        fallbackCoverFrames = screens.isEmpty ? nil : screens.map(\.frame)
        backdrops.forEach { $0.orderOut(nil); $0.close() }
        showBlackout(on: fallbackCoverScreens)
        card?.orderFrontRegardless()
    }

    /// The app is hidden again: remove a fallback cover and go back to the card alone.
    func removeFallbackCover() {
        guard isPresented, isFallbackCover else { return }
        appearance = .minimal
        isFallbackCover = false
        fallbackCoverFrames = nil
        backdrops.forEach { $0.orderOut(nil); $0.close() }
        backdrops = []
        card?.orderFrontRegardless()
    }

    /// Brings the card forward as the key window without activating CahVeil. Since
    /// macOS 14 a menu-bar app cannot take activation from the app in front (it hands
    /// it straight back), so the card is a non-activating panel, like Spotlight: it
    /// takes clicks and keys while the other app keeps the menu bar. Touch ID works either way.
    func focus() {
        guard let card else { return }
        if !backdrops.isEmpty {
            // Rebuild the cover on the current Space rather than leaving it on the old one.
            backdrops.forEach { $0.orderOut(nil); $0.close() }
            showBlackout(on: isFallbackCover ? fallbackCoverScreens : NSScreen.screens)
        }
        settleOnCurrentSpace(card)
        card.orderFrontRegardless()
        card.makeKey()
        // Hiding the locked app makes macOS activate another app a moment later, which
        // takes key focus from the card and with it Touch ID. Take key focus back.
        for delay in [0.2, 0.5, 1.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, let card = self.card, card === self.card, !card.isKeyWindow,
                      card.level == .popUpMenu,              // not while the password dialog is up
                      card.isOnActiveSpace else { return }
                card.makeKey()
            }
        }
    }

    func dismiss() {
        card?.setAuthenticationContext(nil)
        card?.orderOut(nil)
        card?.close()
        card = nil
        shownAt = nil
        isFallbackCover = false
        fallbackCoverFrames = nil
        model.authContext = nil
        backdrops.forEach { $0.orderOut(nil); $0.close() }
        backdrops = []
        sweepOrphans()
    }

    /// Belt and braces: no lock card or cover may outlive the curtain, on any Space.
    // MARK: Background covers (F-01.10)

    /// Clicked: bring the locked app forward so the normal lock card and Touch ID appear.
    var onBackgroundCoverClicked: ((String) -> Void)?
    private var backgroundCovers: [String: [NSPanel]] = [:]

    func hasBackgroundCover(for bundleIdentifier: String) -> Bool { backgroundCovers[bundleIdentifier] != nil }
    var backgroundCoverIDs: [String] { Array(backgroundCovers.keys) }

    /// Covers the displays where a locked app is still showing while it is in the
    /// background (macOS ignores `hide()` for a full-screen app on a second display).
    /// No Touch ID starts here, so nothing takes focus from the display the user is on.
    func showBackgroundCover(for bundleIdentifier: String, appName: String, on screens: [NSScreen]) {
        let frames = Set(screens.map { NSStringFromRect($0.frame) })
        if let existing = backgroundCovers[bundleIdentifier],
           Set(existing.map { NSStringFromRect($0.frame) }) == frames {
            existing.forEach { $0.orderFrontRegardless() }
            return
        }
        removeBackgroundCover(for: bundleIdentifier)
        guard !screens.isEmpty else { return }
        let icon = Self.icon(for: bundleIdentifier)
        backgroundCovers[bundleIdentifier] = screens.map { screen in
            let panel = BackgroundCoverPanel(frame: screen.frame, appName: appName, icon: icon) { [weak self] in
                self?.onBackgroundCoverClicked?(bundleIdentifier)
            }
            panel.orderFrontRegardless()
            return panel
        }
    }

    func removeBackgroundCover(for bundleIdentifier: String) {
        backgroundCovers.removeValue(forKey: bundleIdentifier)?.forEach { $0.orderOut(nil); $0.close() }
    }

    func removeAllBackgroundCovers() {
        backgroundCovers.keys.forEach(removeBackgroundCover)
    }

    func sweepOrphans() {
        for window in NSApp.windows where window is LockCardPanel || window is BackdropPanel {
            guard window !== card, !backdrops.contains(where: { $0 === window }) else { continue }
            window.orderOut(nil)
            window.close()
        }
    }

    private var fallbackCoverScreens: [NSScreen] {
        guard let frames = fallbackCoverFrames else { return NSScreen.screens }
        let screens = NSScreen.screens.filter { frames.contains($0.frame) }
        return screens.isEmpty ? NSScreen.screens : screens
    }

    private func showBlackout(on screens: [NSScreen]) {
        backdrops = screens.map { screen in
            let panel = BackdropPanel(frame: screen.frame)
            panel.orderFrontRegardless()
            return panel
        }
    }

    /// Centre the card on the app's main window, kept inside that screen's visible area.
    private static func cardAnchor(_ frames: [CGRect], _ screens: [NSScreen]) -> CGRect {
        guard let main = frames.first,
              let screen = screens.first(where: { $0.frame.intersects(main) }) else {
            return (NSScreen.main ?? screens[0]).visibleFrame
        }
        let area = main.intersection(screen.visibleFrame)
        return area.width >= LockCardPanel.size.width && area.height >= LockCardPanel.size.height ? area : screen.visibleFrame
    }

    private static func icon(for bundleIdentifier: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

// MARK: - Panels

private final class BackdropPanel: NSPanel {
    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: 100) // under the card (101), over the Dock and menu bar
        // Stays on the Space it was shown on (for example a full-screen app's Space).
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = true
        backgroundColor = NSColor(red: 0.03, green: 0.04, blue: 0.07, alpha: 1)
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

/// A cover for one display where a locked app is still showing in the background.
/// Opaque, out of screenshots and screen sharing, on every Space of that display
/// (including the app's full-screen Space), under the lock card.
private final class BackgroundCoverPanel: NSPanel {
    init(frame: CGRect, appName: String, icon: NSImage?, onClick: @escaping () -> Void) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: 100)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = true
        backgroundColor = NSColor(red: 0.03, green: 0.04, blue: 0.07, alpha: 1)
        ignoresMouseEvents = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        sharingType = .none
        contentView = FirstClickHostingView(rootView: BackgroundCoverView(appName: appName, icon: icon, onClick: onClick))
        setFrame(frame, display: true)
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Takes the click even though the panel never becomes key.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct BackgroundCoverView: View {
    let appName: String
    let icon: NSImage?
    let onClick: () -> Void
    private let accent = Color(red: 0.24, green: 0.78, blue: 0.95)

    var body: some View {
        VStack(spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if let icon { Image(nsImage: icon).resizable() } else { Image(systemName: "app.fill").resizable() }
                }
                .frame(width: 64, height: 64)
                .blur(radius: 1.2)
                .opacity(0.85)
                Image(systemName: "lock.fill")
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(accent))
                    .offset(x: 6, y: 6)
            }
            Text("\(appName) is locked")
                .font(.system(size: 18, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
            Text("Click to unlock with Touch ID or your password")
                .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6))
            HStack(spacing: 6) {
                Image(systemName: "eye.slash.fill").font(.system(size: 10, weight: .semibold))
                Text("CahVeil").font(.system(size: 11, weight: .semibold, design: .rounded)).tracking(1.1)
            }
            .foregroundStyle(accent.opacity(0.8))
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(perform: onClick)
    }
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
        // Non-activating, so taking key focus never starts an activation tug-of-war.
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        becomesKeyOnlyIfNeeded = false
        // Below the system Touch ID / password dialog (level 1000), above everything else we draw.
        level = .popUpMenu
        // Tied to the Space it is shown on: swiping away leaves it there; bringing it
        // forward again (the user returns to the locked app) moves it to the current Space.
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        sharingType = .none
        let container = NSView(frame: CGRect(origin: .zero, size: Self.size))
        let host = NSHostingView(rootView: LockCardView(model: model, onRetry: onRetry,
                                                        onUsePassword: onUsePassword, onNotNow: onNotNow))
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        // Plain AppKit slot for the embedded Touch ID view, so it exists the moment
        // authentication starts (SwiftUI would create it a layout pass later).
        authSlot.frame = CGRect(x: (Self.size.width - Self.authSlotSize) / 2, y: Self.authSlotBottom,
                                width: Self.authSlotSize, height: Self.authSlotSize)
        container.addSubview(authSlot)
        contentView = container
    }

    var onBecameKey: (() -> Void)?
    override func becomeKey() {
        super.becomeKey()
        onBecameKey?()
    }

    static let authSlotSize: CGFloat = 64
    /// Distance from the card's bottom edge; matches the space LockCardView leaves.
    static let authSlotBottom: CGFloat = 104
    private let authSlot = NSView()

    func setAuthenticationContext(_ context: LAContext?) {
        authSlot.subviews.forEach { $0.removeFromSuperview() }
        guard let context else { return }
        // The regular size draws a 64 × 64 glyph, exactly the slot. (The large size is
        // 128 × 128 and was squeezed into the slot, which pushed the glyph off centre.)
        let view = LAAuthenticationView(context: context, controlSize: .regular)
        let size = view.fittingSize.width > 0 ? view.fittingSize : authSlot.bounds.size
        view.frame = CGRect(x: (authSlot.bounds.width - size.width) / 2, y: (authSlot.bounds.height - size.height) / 2,
                            width: size.width, height: size.height)
        authSlot.addSubview(view)
        orderFrontRegardless()
        contentView?.layoutSubtreeIfNeeded()
        displayIfNeeded()
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    // Escape must not dismiss the card (B-13): swallow cancelOperation.
    override func cancelOperation(_ sender: Any?) {}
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
            Spacer(minLength: 0)
            actions.padding(.bottom, 22)
        }
        // Fixed position: the AppKit Touch ID slot (LockCardPanel.authSlotBottom) lines up with it.
        .overlay(alignment: .bottom) {
            authArea.frame(height: 76).padding(.bottom, 98)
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
        if model.status == .authenticating, model.authContext != nil {
            Color.clear.frame(width: 64, height: 64) // the AppKit Touch ID slot sits here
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
