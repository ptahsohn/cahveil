import AppKit
import Combine

/// Thin, impure shell around the Security Policy Engine (ARCHITECTURE §3.1).
/// It turns system activity into `PolicyEvent`s, feeds them to the engine one at a
/// time, and executes the returned commands. It never decides anything itself.
@MainActor
final class PolicyRuntime: ObservableObject {
    static let shared = PolicyRuntime()

    @Published private(set) var mode: ProtectionMode = .active
    @Published private(set) var degraded: DegradedReason?
    @Published private(set) var settingsUnlockedUntil: Date?
    /// Whether the keyboard and mouse filter for locked apps is working (F-01.9).
    @Published private(set) var inputGuardStatus: InputGuard.Status = .off

    /// Called once the engine has authorised a quit.
    var onQuitAuthorised: (() -> Void)?
    /// Restart to update authorised (F-19.8).
    var onUpdateAuthorised: (() -> Void)?
    /// Reset authorised: the app erases its data and starts again (SettingsReset).
    var onResetAuthorised: (() -> Void)?

    static let settingsSessionLength: TimeInterval = 5 * 60

    private var engine: SecurityPolicyEngine
    private let store: ProtectionStore
    private let auth = AuthenticationService()
    private let shield = PrivacyShieldService()
    private let macLockMonitor = MacLockMonitor()
    private let idleMonitor = IdleMonitor()
    private var subscriptions = Set<AnyCancellable>()
    private var timers: [TimerID: Timer] = [:]
    private var settingsTimer: Timer?
    private var queue: [PolicyEvent] = []
    private var isProcessing = false
    private var started = false
    private var preferPasswordNext = false
    /// Once a second while any app is tracked, check that its process still exists:
    /// the workspace "did terminate" notification does not always arrive (seen with
    /// WhatsApp quit by AppleScript while hidden: the card stayed up until its 60 s
    /// timeout). Plain polling, no KVO on NSRunningApplication: observing `isTerminated`
    /// crashed when the observed object was deallocated.
    private var liveCheckTimer: Timer?
    private var coverRecovery = CoverRecovery()
    private var backgroundExposure = BackgroundExposure()
    private var hideGrace = HideGrace()
    private var fallbackCovers = FallbackCoverLog()
    private static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    /// When CahVeil last asked macOS to hide each app (see isEchoOfOwnHide).
    private var lastHideAt: [String: Date] = [:]
    /// The last app the user was in that is not locked, to hand focus back to.
    private weak var lastUnlockedFrontApp: NSRunningApplication?
    private let ownBundleID = Bundle.main.bundleIdentifier ?? "com.cahveil.app"

    init(store: ProtectionStore? = nil) {
        let store = store ?? .shared
        self.store = store
        let restored = store.loadMode()
        engine = SecurityPolicyEngine(state: PolicyState(mode: restored))
        mode = restored
    }

    var isLockCardUp: Bool { engine.state.curtainApp != nil }

    var isSettingsUnlocked: Bool {
        guard let until = settingsUnlockedUntil else { return false }
        return until > Date()
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        shield.onRetry = { [weak self] in
            guard let self, let id = self.engine.state.curtainApp else { return }
            self.send(.unlockRequested(bundleIdentifier: id))
        }
        shield.onUsePassword = { [weak self] in
            guard let self, let id = self.engine.state.curtainApp else { return }
            if case .authenticating(let requestID) = self.engine.lockState(of: id) {
                self.auth.switchToPassword(requestID: requestID)
                self.shield.attach(nil)
            } else {
                self.preferPasswordNext = true
                self.send(.unlockRequested(bundleIdentifier: id))
                self.preferPasswordNext = false
            }
        }
        shield.onNotNow = { [weak self] in self?.send(.lockCardDismissed) }
        InputGuard.shared.onStatusChange = { [weak self] status in
            self?.inputGuardStatus = status
            #if DEBUG
            self?.debugNote("inputGuard \(status)")
            #endif
        }
        InputGuard.shared.start()
        shield.onBackgroundCoverClicked = { [weak self] id in
            guard let self, let ref = self.engine.state.apps[id]?.ref else { return }
            self.send(.appActivated(ref)) // the normal lock card and Touch ID
        }
        HotkeyService.shared.registerEmergencyRecovery { [weak self] in
            // Clears every CahVeil cover; one still needed comes back at the next check.
            self?.shield.removeAllBackgroundCovers()
            self?.send(.emergencyRecoveryRequested)
        }

        observeWorkspace()
        macLockMonitor.onLock = { [weak self] trigger in self?.send(.macLocked(trigger)) }
        macLockMonitor.start()
        idleMonitor.onPoll = { [weak self] seconds in self?.send(.idleReached(seconds: seconds)) }
        // @Published fires before the property changes; the main-queue hop reads the new value.
        store.$applications.map { _ in () }.dropFirst()
            .merge(with: store.$idleTimeout.map { _ in () }.dropFirst())
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.configurationDidChange() }
            .store(in: &subscriptions)

        if case .paused(let until?) = mode { schedule(.pauseEnd, at: until) }
        configurationDidChange()
    }

    // MARK: Requests from the UI

    func request(_ action: PrivilegedAction) { send(.privilegedActionRequested(action)) }

    func endSettingsSession() {
        settingsUnlockedUntil = nil
        settingsTimer?.invalidate()
        syncIdleMonitor()
    }

    // MARK: Event pump

    func send(_ event: PolicyEvent) {
        queue.append(event)
        guard !isProcessing else { return } // re-entrant sends run after the current event
        isProcessing = true
        defer { isProcessing = false }
        while !queue.isEmpty {
            let next = queue.removeFirst()
            let commands = engine.handle(next, at: Date())
            #if DEBUG
            debugTrace(next, commands)
            #endif
            commands.forEach(execute)
            mode = engine.state.mode
            degraded = engine.state.degraded
        }
        syncInputGuard()
        pruneBackgroundCovers()
        syncLiveCheck()
        syncIdleMonitor()
        // The engine is the source of truth: with no curtain, nothing may stay on screen.
        if engine.state.curtainApp == nil, shield.isPresented { shield.dismiss() }
        if engine.state.curtainApp == nil { shield.sweepOrphans() }
        hideGrace.keep(only: lockedAppIDs)
        syncFallbackCoverLog()
    }

    /// Logs the end of every fallback cover that is gone, however it went (F-11).
    private func syncFallbackCoverLog() {
        var card: Set<String> = []
        if shield.isFallbackCover, let id = engine.state.curtainApp { card = [id] }
        fallbackCovers.sync(.card, stillUp: card, state: engine.state).forEach(record)
        fallbackCovers.sync(.background, stillUp: Set(shield.backgroundCoverIDs), state: engine.state).forEach(record)
    }

    /// CahVeil is quitting: its covers go with it.
    func recordCoversEndedByQuit() {
        fallbackCovers.endAll(reason: "cahveilQuit").forEach(record)
    }

    /// Fail closed: the app with the lock card is still on screen, so cover it.
    private func coverUnderCard(_ app: NSRunningApplication, _ id: String) {
        shield.escalateToFullCover(on: screensShowing(app))
        if shield.isFallbackCover {
            recordIfAny(fallbackCovers.began(.card, id))
        } else {
            // No card is up to cover under (shieldFailed): there is no cover to end later.
            record(.init(.degradedEntered, id, ["reason": "hideFailed"]))
        }
    }

    /// Polls idle time only while there is something it could lock.
    private func syncIdleMonitor() {
        let anyUnlocked = !engine.isPaused && engine.state.apps.contains { id, app in
            guard case .unlocked = app.lock else { return false }
            return engine.state.policies[id]?.idleTimeout != nil
        }
        let settingsOpen = settingsUnlockedUntil != nil
            && engine.state.policies.values.contains { $0.idleTimeout != nil }
        idleMonitor.setRunning(anyUnlocked || settingsOpen)
    }

    /// Keeps one `isTerminated` observer per tracked process and reports any tracked
    /// process that is already gone. Reporting a quit can only make the engine forget
    /// an app, and a forgotten app starts locked again, so a false report fails closed.
    private func syncLiveCheck() {
        if !engine.state.apps.isEmpty, liveCheckTimer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.liveCheck() }
            }
            RunLoop.main.add(timer, forMode: .common)
            liveCheckTimer = timer
        } else if engine.state.apps.isEmpty {
            liveCheckTimer?.invalidate()
            liveCheckTimer = nil
        }
        // `send` is still mid-event here (re-entrant sends would only queue), so check next turn.
        Task { @MainActor [weak self] in self?.reportGoneProcesses() }
    }

    /// Once a second while any app is tracked.
    private func liveCheck() {
        reportGoneProcesses()
        checkCardSpace()
        checkCover()
        checkBackgroundExposure()
    }

    /// Hides a locked app and remembers when, so the activation macOS sometimes sends
    /// back for a full-screen app it will not hide is not taken for the user's own.
    private func hideLocked(_ app: NSRunningApplication, _ id: String) {
        lastHideAt[id] = Date()
        app.hide()
    }

    /// Displays where the app has windows on screen right now.
    private func screensShowing(_ app: NSRunningApplication) -> [NSScreen] {
        let frames = WindowInspector.windowFrames(pid: app.processIdentifier, onScreenOnly: true)
        return NSScreen.screens.filter { screen in frames.contains { screen.frame.intersects($0) } }
    }

    /// True when a locked app comes forward within 1.5 s of CahVeil hiding it, while it
    /// is still on screen only on displays the pointer is not on: macOS answering our
    /// hide of a full-screen app on another display, not the user switching to it.
    private func isEchoOfOwnHide(_ app: NSRunningApplication, _ id: String) -> Bool {
        guard let hiddenAt = lastHideAt[id], Date().timeIntervalSince(hiddenAt) < 1.5,
              engine.state.curtainApp != id, !engine.isPaused else { return false }
        if case .unlocked = engine.lockState(of: id) { return false }
        if engine.lockState(of: id) == nil { return false }
        let screens = screensShowing(app)
        let pointer = NSEvent.mouseLocation
        return !screens.isEmpty && !screens.contains { $0.frame.contains(pointer) }
    }

    /// After every event: a background cover goes as soon as its app is unlocked, quits,
    /// gets the lock card, or protection is paused (the once-a-second check may have stopped).
    private func pruneBackgroundCovers() {
        for id in shield.backgroundCoverIDs {
            let keep: Bool = {
                guard !engine.isPaused, engine.state.curtainApp != id, let app = engine.state.apps[id] else { return false }
                if case .unlocked = app.lock { return false }
                return true
            }()
            if !keep {
                shield.removeBackgroundCover(for: id)
                backgroundExposure.forget(id)
            }
        }
    }

    /// F-01.10: a locked app in the background that macOS will not hide (full screen on
    /// a second display) gets its displays covered until it is really gone or unlocked.
    private func checkBackgroundExposure() {
        var ids = Set(engine.state.apps.keys)
        ids.formUnion(shield.backgroundCoverIDs)
        for id in ids {
            let tracked = engine.state.apps[id]
            let app = tracked.flatMap { running($0.ref) }
            var locked = false
            if let tracked, app != nil, !engine.isPaused {
                if case .unlocked = tracked.lock { locked = false } else { locked = true }
            }
            let frames = app.map { WindowInspector.windowFrames(pid: $0.processIdentifier, onScreenOnly: true) } ?? []
            let onScreen = app.map { !$0.isHidden || !frames.isEmpty } ?? false
            if app != nil, !onScreen { hideGrace.ended(id) }
            let isCurtainApp = engine.state.curtainApp == id
            let action = backgroundExposure.tick(id, locked: locked, isCurtainApp: isCurtainApp,
                                                 onScreen: onScreen, coverUp: shield.hasBackgroundCover(for: id),
                                                 hideInProgress: hideGrace.isWaiting(id, at: Self.uptime))
            switch action {
            case .none:
                break
            case .uncover:
                shield.removeBackgroundCover(for: id)
                let reason = locked && !isCurtainApp ? FallbackCoverLog.Kind.background.hiddenReason
                    : FallbackCoverLog.endReason(for: id, .background, engine.state)
                recordIfAny(fallbackCovers.ended(.background, id, reason: reason))
            case .rehideAndCover:
                guard let app, let ref = tracked?.ref else { break }
                // Hide once; macOS refuses again and again for full screen on another
                // display, and each try can bring the app forward. The cover holds it.
                if !shield.hasBackgroundCover(for: id) { hideLocked(app, id) }
                let screens = NSScreen.screens.filter { screen in frames.contains { screen.frame.intersects($0) } }
                // No frames this second (its display switched Space): keep the cover it has.
                if !screens.isEmpty {
                    recordIfAny(fallbackCovers.began(.background, id))
                    shield.showBackgroundCover(for: id, appName: ref.displayName, on: screens)
                }
                // Without the keyboard guard, also take it out of full screen so hide() works.
                if inputGuardStatus != .running, FullScreenControl.exitFullScreen(pid: app.processIdentifier) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                        guard let self, self.isStillLocked(ref), let app = self.running(ref) else { return }
                        self.hideLocked(app, ref.bundleIdentifier)
                    }
                }
            }
        }
    }

    /// The lock card's cover: keep failing closed while the app shows itself, and drop a
    /// fallback cover once the app has stayed hidden (CoverRecovery).
    private func checkCover() {
        guard let id = engine.state.curtainApp, shield.isPresented, !engine.isPaused,
              let ref = engine.state.apps[id]?.ref, let app = running(ref) else {
            coverRecovery.reset()
            return
        }
        let hidden = app.isHidden
        let hasWindows = WindowInspector.hasOnScreenWindows(pid: app.processIdentifier)
        if hidden, !hasWindows { hideGrace.ended(id) }
        let action = coverRecovery.tick(appHidden: hidden, appHasWindowsOnScreen: hasWindows,
                                        coverUp: shield.isFullCover, coverIsFallback: shield.isFallbackCover,
                                        hideInProgress: hideGrace.isWaiting(id, at: Self.uptime))
        switch action {
        case .none:
            break
        case .rehideAndCover:
            hideLocked(app, id)
            if !shield.isFullCover { coverUnderCard(app, id) }
        case .removeFallbackCover:
            shield.removeFallbackCover()
            recordIfAny(fallbackCovers.ended(.card, id, reason: FallbackCoverLog.Kind.card.hiddenReason))
        }
    }

    /// The Space-change notification can come while the card is still settling (and is
    /// then ignored), or not at all. Re-check every second, so a card left on another
    /// Space never lingers until its 60 s timeout.
    private func checkCardSpace() {
        spaceDidChange()
    }

    /// Reports every tracked process that no longer exists (`kill` with signal 0 only
    /// checks the pid). A wrong "gone" only makes the engine forget the app, which
    /// locks it again on its next activation, so it fails closed.
    private func reportGoneProcesses() {
        let tracked = engine.state.apps.values.map { ($0.ref.pid, $0.ref.bundleIdentifier) }
        for (pid, id) in tracked where kill(pid, 0) != 0 && errno == ESRCH {
            processTerminated(pid: pid, bundleIdentifier: id)
        }
    }

    /// One path for both signals (notification and poll), so a quit is reported
    /// once, and a late report for an old process never clears a newer one.
    private func processTerminated(pid: pid_t, bundleIdentifier id: String) {
        lastWindowFrames[pid] = nil
        guard engine.state.apps[id]?.ref.pid == pid else { return }
        send(.appTerminated(bundleIdentifier: id))
    }

    /// Every tracked app that is not unlocked gets no keyboard or mouse input.
    private func syncInputGuard() {
        InputGuard.shared.setLocked(Set(lockedAppIDs.compactMap { engine.state.apps[$0]?.ref.pid }))
    }

    /// Every tracked app that is not unlocked; none while paused.
    private var lockedAppIDs: Set<String> {
        engine.isPaused ? [] : Set(engine.state.apps.compactMap { id, app in
            if case .unlocked = app.lock { return nil }
            return id
        })
    }

    private func execute(_ command: PolicyCommand) {
        switch command {
        case .hideApp(let ref):
            hideGrace.asked(ref.bundleIdentifier, at: Self.uptime)
            if let app = running(ref) { hideLocked(app, ref.bundleIdentifier) }
            verifyHidden(ref)
        case .unhideAndActivate(let ref):
            hideGrace.ended(ref.bundleIdentifier)
            guard let app = running(ref) else { return }
            app.unhide()
            app.activate()
        case .presentCurtain(let ref, let appearance):
            let drawn = shield.present(appName: ref.displayName, bundleIdentifier: ref.bundleIdentifier,
                                       appearance: appearance, windowFrames: cardAnchorFrames(for: ref))
            send(drawn ? .shieldPresented(bundleIdentifier: ref.bundleIdentifier)
                       : .shieldFailed(bundleIdentifier: ref.bundleIdentifier))
        case .updateCard(let status):
            shield.update(status)
        case .dismissCurtain:
            shield.dismiss()
        case .focusLockCard:
            // Never pull focus away from a system password dialog.
            if !auth.isShowingSystemDialog { shield.focus() }
        case .requestAuthentication(let requestID, let purpose, let reason):
            let done: @MainActor (AuthOutcome) -> Void = { [weak self] outcome in
                self?.send(.authCompleted(requestID: requestID, outcome: outcome))
            }
            if case .unlockApp = purpose, shield.isPresented, !preferPasswordNext {
                // Touch ID inside the lock card: one prompt, owned by CahVeil.
                auth.authenticateEmbedded(requestID: requestID, reason: reason,
                                          attach: { [weak self] context in self?.shield.attach(context) },
                                          completion: done)
            } else {
                if case .unlockApp = purpose { shield.attach(nil) }
                auth.authenticateWithSystemDialog(requestID: requestID, reason: reason, completion: done)
            }
        case .cancelAuthentication(let requestID):
            auth.cancel(requestID: requestID)
        case .performPrivilegedAction(let action):
            perform(action)
        case .endSettingsSession:
            if settingsUnlockedUntil != nil { endSettingsSession() }
        case .scheduleTimer(let id, let date):
            schedule(id, at: date)
        case .cancelTimer(let id):
            timers.removeValue(forKey: id)?.invalidate()
        case .record(let event):
            record(event)
        case .setDegraded:
            break // published from engine state after each event
        case .persistMode(let mode):
            store.saveMode(mode)
        }
    }

    /// Sends a security event to the unified log and the Security Events store (F-11).
    /// The display name comes from the engine's view of the app; nothing else is added.
    private func record(_ event: SecurityEventRecord) {
        let name = event.bundleIdentifier.flatMap { id in
            engine.state.apps[id]?.ref.displayName ?? engine.state.policies[id]?.displayName
        }
        SecurityEventLog.record(event, appDisplayName: name)
    }

    private func recordIfAny(_ event: SecurityEventRecord?) {
        if let event { record(event) }
    }

    private func perform(_ action: PrivilegedAction) {
        switch action {
        case .quit:
            onQuitAuthorised?()
        case .delist(let id):
            store.remove(bundleIdentifier: id)
        case .disableLaunchAtLogin:
            LoginItem.shared.turnOff()
        case .editSettings:
            settingsUnlockedUntil = Date().addingTimeInterval(Self.settingsSessionLength)
            settingsTimer?.invalidate()
            settingsTimer = Timer.scheduledTimer(withTimeInterval: Self.settingsSessionLength, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.endSettingsSession() }
            }
        case .installUpdate:
            onUpdateAuthorised?()
        case .reset:
            onResetAuthorised?()
        case .pause, .resume:
            break
        }
    }

    private func schedule(_ id: TimerID, at date: Date) {
        timers.removeValue(forKey: id)?.invalidate()
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.timers[id] = nil
                self?.send(.timerFired(id))
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        timers[id] = timer
    }

    // MARK: Signals

    private func configurationDidChange() {
        send(.configurationChanged(store.policies))
        let refs = NSWorkspace.shared.runningApplications.compactMap(makeRef)
        send(.startupScan(refs))
    }

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        func apps(_ name: Notification.Name) -> AnyPublisher<NSRunningApplication, Never> {
            center.publisher(for: name)
                .compactMap { $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication }
                .eraseToAnyPublisher()
        }
        apps(NSWorkspace.didLaunchApplicationNotification)
            .sink { [weak self] app in
                guard let self, let ref = self.makeRef(app) else { return }
                self.send(.appLaunched(ref))
            }
            .store(in: &subscriptions)
        apps(NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] app in
                guard let self, let ref = self.makeRef(app) else { return }
                if self.isEchoOfOwnHide(app, ref.bundleIdentifier) {
                    // macOS brought a full-screen app on another display forward because
                    // we hid it. The user is elsewhere: keep its cover, no card, and hand
                    // focus back to where they were.
                    self.record(.init(.nonLockableIgnored, ref.bundleIdentifier, ["reason": "activationAfterHide"]))
                    self.lastUnlockedFrontApp?.activate()
                    return
                }
                if self.engine.lockState(of: ref.bundleIdentifier) == nil || {
                    if case .unlocked = self.engine.lockState(of: ref.bundleIdentifier) { return true }
                    return false
                }() {
                    self.lastUnlockedFrontApp = app
                }
                self.rememberWindowFrames(app)
                self.send(.appActivated(ref))
            }
            .store(in: &subscriptions)
        apps(NSWorkspace.didDeactivateApplicationNotification)
            .sink { [weak self] app in
                guard let self, let ref = self.makeRef(app) else { return }
                self.rememberWindowFrames(app)
                self.send(.appDeactivated(ref))
                self.checkWindowsClosed(app, ref)
            }
            .store(in: &subscriptions)
        // Swiping to another Space or the desktop: the card does not follow. Close it
        // (the app stays hidden and locked, the keyboard guard stays on); opening the
        // app again shows it on that Space.
        center.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .sink { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.spaceDidChange() }
            }
            .store(in: &subscriptions)
        apps(NSWorkspace.didTerminateApplicationNotification)
            .sink { [weak self] app in
                guard let id = app.bundleIdentifier else { return }
                self?.processTerminated(pid: app.processIdentifier, bundleIdentifier: id)
            }
            .store(in: &subscriptions)
    }

    private func spaceDidChange() {
        guard engine.state.curtainApp != nil, shield.isPresented, !shield.isCardOnActiveSpace,
              !auth.isShowingSystemDialog,
              let shown = shield.shownAt, Date().timeIntervalSince(shown) > PrivacyShieldService.spaceSettleTime else { return }
        send(.lockCardDismissed)
    }

    /// F-03.4: Messages, Mail and others keep running after Cmd+Q. If an unlocked
    /// protected app is left visible with no windows, its unlock is cleared.
    private func checkWindowsClosed(_ app: NSRunningApplication, _ ref: AppRef) {
        guard case .unlocked = engine.lockState(of: ref.bundleIdentifier) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, !app.isTerminated, !app.isHidden, !app.isActive,
                  !WindowInspector.hasOnScreenWindows(pid: app.processIdentifier) else { return }
            self.send(.appWindowsClosed(bundleIdentifier: ref.bundleIdentifier))
        }
    }

    /// Some launch paths (`open -a`, Dock clicks during app launch) unhide the app
    /// again right after we hide it, and macOS ignores `hide()` for full-screen windows,
    /// which live in their own Space. Re-check briefly and hide again while the app is
    /// locked. If it is still on screen, fail closed (F-01.4, F-01.9):
    /// - show the lock card for it if it is in front,
    /// - cover every display (the cover joins full-screen Spaces),
    /// - if the input filter is not running, take its windows out of full screen and hide again.
    private func verifyHidden(_ ref: AppRef) {
        for delay in [0.15, 0.5, 1.2] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, let app = self.running(ref), self.isStillLocked(ref) else { return }
                let visible = !app.isHidden || WindowInspector.hasOnScreenWindows(pid: app.processIdentifier)
                guard visible else {
                    self.hideGrace.ended(ref.bundleIdentifier)
                    return
                }
                if self.shield.hasBackgroundCover(for: ref.bundleIdentifier) { return } // held by its cover
                self.hideLocked(app, ref.bundleIdentifier)
                guard delay >= 0.5 else { return }
                if self.engine.state.curtainApp != ref.bundleIdentifier, app.isActive,
                   !self.isEchoOfOwnHide(app, ref.bundleIdentifier) {
                    self.send(.appActivated(ref)) // brings up the card for it
                } else if self.engine.state.curtainApp != ref.bundleIdentifier {
                    // In the background, for example full screen on another display.
                    self.checkBackgroundExposure()
                }
                if self.engine.state.curtainApp == ref.bundleIdentifier, !self.shield.isFullCover {
                    self.coverUnderCard(app, ref.bundleIdentifier)
                }
                if delay == 1.2, self.inputGuardStatus != .running, FullScreenControl.exitFullScreen(pid: app.processIdentifier) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                        guard let self, self.isStillLocked(ref), let app = self.running(ref) else { return }
                        self.hideLocked(app, ref.bundleIdentifier)
                    }
                }
            }
        }
    }

    private func isStillLocked(_ ref: AppRef) -> Bool {
        guard let state = engine.lockState(of: ref.bundleIdentifier), !engine.isPaused else { return false }
        if case .unlocked = state { return false }
        return true
    }

    /// Where the app's windows are, for placing the lock card. Frames are remembered from
    /// when the app was last visible, because a locked app is already hidden.
    private var lastWindowFrames: [pid_t: [CGRect]] = [:]

    private func rememberWindowFrames(_ app: NSRunningApplication) {
        let frames = WindowInspector.windowFrames(pid: app.processIdentifier, onScreenOnly: true)
        if !frames.isEmpty { lastWindowFrames[app.processIdentifier] = frames }
    }

    private func cardAnchorFrames(for ref: AppRef) -> [CGRect] {
        let live = WindowInspector.windowFrames(pid: ref.pid, onScreenOnly: true)
        if !live.isEmpty { return live }
        if let remembered = lastWindowFrames[ref.pid], !remembered.isEmpty { return remembered }
        return WindowInspector.windowFrames(pid: ref.pid, onScreenOnly: false)
    }

    private func makeRef(_ app: NSRunningApplication) -> AppRef? {
        guard let id = app.bundleIdentifier, id != ownBundleID else { return nil }
        return AppRef(bundleIdentifier: id, pid: app.processIdentifier,
                      displayName: app.localizedName ?? id,
                      isRegular: app.activationPolicy == .regular)
    }

    private func running(_ ref: AppRef) -> NSRunningApplication? {
        if let app = NSRunningApplication(processIdentifier: ref.pid), !app.isTerminated { return app }
        return NSRunningApplication.runningApplications(withBundleIdentifier: ref.bundleIdentifier).first
    }

    #if DEBUG
    /// Development aid: set CVL_TRACE_FILE to a path to append every event and the
    /// commands it produced. Compiled out of Release builds.
    private func debugTrace(_ event: PolicyEvent, _ commands: [PolicyCommand]) {
        debugNote("\(event)\n" + commands.map { "    -> \($0)\n" }.joined(), raw: true)
    }

    private func debugNote(_ text: String, raw: Bool = false) {
        guard let path = ProcessInfo.processInfo.environment["CVL_TRACE_FILE"] else { return }
        let line = "\(Date()) " + text + (raw ? "" : "\n")
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close()
        } else {
            FileManager.default.createFile(atPath: path, contents: Data(line.utf8))
        }
    }
    #endif
}
