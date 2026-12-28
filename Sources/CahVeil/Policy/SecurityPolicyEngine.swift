import Foundation

/// Applications that can never be protected (FEATURE-SPECS F-05.2). Locking any of
/// these could leave the user unable to recover the Mac.
enum NonLockableApps {
    static let bundleIdentifiers: Set<String> = [
        "com.apple.finder",
        "com.apple.systempreferences",
        "com.apple.Settings",
        "com.apple.Terminal",
        "com.apple.ActivityMonitor",
        "com.apple.Console",
        "com.apple.keychainaccess",
        "com.apple.loginwindow",
        "com.apple.SecurityAgent",
        "com.apple.coreautha",
        "com.cahveil.app",
        "com.cahvaultlock.app",   // the app's name before the CahVeil rename
    ]

    static func contains(_ bundleIdentifier: String) -> Bool {
        bundleIdentifiers.contains(bundleIdentifier)
    }
}

struct PolicyState: Equatable, Sendable {
    var mode: ProtectionMode = .active
    var policies: [String: AppPolicy] = [:]
    var apps: [String: AppRuntime] = [:]
    /// The app whose lock curtain is currently on screen, if any. At most one.
    var curtainApp: String?
    var pendingPrivileged: [UUID: PrivilegedAction] = [:]
    var lastTrustedAuthAt: Date?
    /// When apps were last locked because the Mac was left (sleep, screen lock, idle).
    var lastUnattendedLockAt: Date?
    var degraded: DegradedReason?
}

/// The single decision-maker (ARCHITECTURE §3). `handle` is pure: it reads only its
/// arguments and its own state, performs no I/O, and returns the commands the runtime
/// must execute in order. Identifiers come from an injected generator so tests can
/// replay sequences deterministically.
struct SecurityPolicyEngine {
    static let privilegedAuthFreshness: TimeInterval = 30
    static let lockCardTimeout: TimeInterval = 60
    /// Hiding the front app makes macOS activate the next one, which may be another app
    /// that was locked in the same step. For this long after an unattended lock, such an
    /// activation only hides the app again: no card and no Touch ID prompt for someone who
    /// is not there. Shorter than the runtime's first "is it still visible" check that can
    /// bring up the card (0.5 s), so an app macOS refuses to hide is still covered.
    static let unattendedLockSettle: TimeInterval = 0.4

    private(set) var state: PolicyState
    private let makeID: () -> UUID

    init(state: PolicyState = PolicyState(), makeID: @escaping () -> UUID = UUID.init) {
        self.state = state
        self.makeID = makeID
    }

    var isPaused: Bool {
        if case .paused = state.mode { return true }
        return false
    }

    func lockState(of bundleIdentifier: String) -> AppLockState? {
        state.apps[bundleIdentifier]?.lock
    }

    mutating func handle(_ event: PolicyEvent, at now: Date) -> [PolicyCommand] {
        var out: [PolicyCommand] = []
        switch event {
        case .configurationChanged(let policies):
            configure(policies, &out)
        case .startupScan(let refs):
            for ref in refs where isProtected(ref.bundleIdentifier) {
                if let existing = state.apps[ref.bundleIdentifier], existing.ref.pid == ref.pid { continue }
                track(ref, lock: .locked)
                // While paused nothing is hidden, but the reset of any earlier unlock is still logged.
                guard !isPaused else {
                    out.append(.record(.init(.startupScanLocked, ref.bundleIdentifier, ["reason": "paused"])))
                    continue
                }
                out.append(.hideApp(ref))
                out.append(.record(.init(.startupScanLocked, ref.bundleIdentifier)))
            }
        case .appLaunched(let ref):
            guard isProtected(ref.bundleIdentifier) else { break }
            // The launch notification can arrive after the first activation; never
            // reset a lock that is already in progress for the same process.
            if state.apps[ref.bundleIdentifier]?.ref.pid == ref.pid { break }
            track(ref, lock: .locked)
            guard !isPaused else {
                out.append(.record(.init(.appLaunchedProtected, ref.bundleIdentifier, ["reason": "paused"])))
                break
            }
            out.append(.hideApp(ref))
            out.append(.record(.init(.appLaunchedProtected, ref.bundleIdentifier)))
        case .appActivated(let ref):
            activated(ref, now, &out)
        case .appDeactivated(let ref):
            deactivated(ref, &out)
        case .appTerminated(let id):
            if state.curtainApp == id {
                out.append(.record(.init(.lockAbandoned, id, ["reason": "appQuit"])))
                collapseCurtain(&out)
            }
            if case .unlocked = state.apps[id]?.lock {
                out.append(.record(.init(.unlockClearedOnQuit, id)))
            }
            state.apps[id] = nil
        case .appWindowsClosed(let id):
            if case .unlocked = state.apps[id]?.lock {
                state.apps[id]?.lock = .locked
                out.append(.record(.init(.unlockClearedOnQuit, id, ["reason": "windowsClosed"])))
            }
        case .unlockRequested(let id):
            guard !isPaused, state.curtainApp == id, let app = state.apps[id], app.lock == .locked else { break }
            out.append(.record(.init(.lockReasserted, id, ["reason": "unlockRetry"])))
            beginAuthentication(for: app.ref, now, &out)
        case .authCompleted(let requestID, let outcome):
            authCompleted(requestID, outcome, now, &out)
        case .emergencyRecoveryRequested:
            out.append(.record(.init(.emergencyRecoveryUsed, state.curtainApp)))
            collapseCurtain(&out)
        case .lockCardDismissed:
            if let id = state.curtainApp { out.append(.record(.init(.lockAbandoned, id, ["reason": "dismissed"]))) }
            collapseCurtain(&out)
        case .privilegedActionRequested(let action):
            if !action.needsFreshAuth, let last = state.lastTrustedAuthAt, now.timeIntervalSince(last) <= Self.privilegedAuthFreshness, now >= last {
                out.append(.record(.init(.privilegedActionAuthorised, nil, ["action": action.logName, "freshAuth": "reused"])))
                perform(action, now, &out)
            } else {
                let requestID = makeID()
                state.pendingPrivileged[requestID] = action
                out.append(.requestAuthentication(requestID: requestID, purpose: .privileged(action), reason: action.authReason))
            }
        case .timerFired(.pauseEnd):
            if case .paused(let until?) = state.mode, until <= now { resume(&out) }
        case .timerFired(.cardTimeout):
            if let id = state.curtainApp {
                out.append(.record(.init(.lockCardTimedOut, id)))
                collapseCurtain(&out)
            }
        case .macLocked(let trigger):
            macLocked(trigger, now, &out)
        case .idleReached(let seconds):
            idleReached(seconds, now, &out)
        case .shieldFailed(let id):
            state.degraded = .shieldUnavailable
            out.append(.setDegraded(.shieldUnavailable))
            out.append(.record(.init(.degradedEntered, id, ["reason": DegradedReason.shieldUnavailable.rawValue])))
            if let ref = state.apps[id]?.ref { out.append(.hideApp(ref)) }
        case .shieldPresented(let id):
            // A card on screen proves the shield works again (F-02.2). Nothing else changes.
            guard state.degraded == .shieldUnavailable else { break }
            state.degraded = nil
            out.append(.setDegraded(nil))
            out.append(.record(.init(.degradedCleared, id, ["reason": "lockCardShown"])))
        }
        return out
    }

    // MARK: - Event handlers

    private mutating func configure(_ policies: [AppPolicy], _ out: inout [PolicyCommand]) {
        var next: [String: AppPolicy] = [:]
        for policy in policies {
            if NonLockableApps.contains(policy.bundleIdentifier) {
                out.append(.record(.init(.nonLockableIgnored, policy.bundleIdentifier)))
                continue
            }
            next[policy.bundleIdentifier] = policy
        }
        state.policies = next
        for id in state.apps.keys.sorted() where next[id] == nil {
            if state.curtainApp == id {
                out.append(.record(.init(.lockAbandoned, id, ["reason": "delisted"])))
                collapseCurtain(&out)
            }
            state.apps[id] = nil
        }
    }

    private mutating func activated(_ ref: AppRef, _ now: Date, _ out: inout [PolicyCommand]) {
        let id = ref.bundleIdentifier
        guard isProtected(id) else {
            // Another app coming forward changes nothing. The locked app is hidden, so
            // its content and keyboard input are safe whatever is in front, and the lock
            // card (which covers only where the app was) stays until the user unlocks,
            // presses Not Now, or it times out. Not reacting also avoids focus fights:
            // hiding an app makes macOS activate another one, and some apps take focus
            // straight back. (Revised F-01.8 after the second hands-on test.)
            return
        }
        if state.apps[id] == nil || state.apps[id]?.ref.pid != ref.pid {
            track(ref, lock: .locked)
        } else {
            state.apps[id]?.ref = ref
        }
        guard !isPaused, let app = state.apps[id] else { return }

        switch app.lock {
        case .unlocked:
            if let other = state.curtainApp, other != id { abandonCurtain(of: other, &out) }
        case .authenticating:
            // Each re-hide makes macOS activate another app again; restart the settle window.
            out.append(.hideApp(ref))
            out.append(.focusLockCard)
            out.append(.record(.init(.lockReasserted, id)))
        case .locked:
            if state.curtainApp == id {
                out.append(.hideApp(ref))
                out.append(.focusLockCard)
                out.append(.record(.init(.lockReasserted, id)))
                // Coming back to the app after a cancelled or failed attempt: start Touch ID
                // again straight away, so a touch works without clicking the card first.
                beginAuthentication(for: ref, now, &out)
            } else if let lockedAt = state.lastUnattendedLockAt, now >= lockedAt,
                      now.timeIntervalSince(lockedAt) < Self.unattendedLockSettle {
                out.append(.hideApp(ref))
                out.append(.record(.init(.lockReasserted, id, ["reason": "unattended"])))
            } else {
                if let other = state.curtainApp { abandonCurtain(of: other, &out) }
                out.append(.hideApp(ref))
                out.append(.presentCurtain(ref, appearance: state.policies[id]?.appearance ?? .minimal))
                state.curtainApp = id
                out.append(.record(.init(.lockShown, id)))
                beginAuthentication(for: ref, now, &out)
            }
        }
    }

    private mutating func deactivated(_ ref: AppRef, _ out: inout [PolicyCommand]) {
        let id = ref.bundleIdentifier
        guard !isPaused, let policy = state.policies[id], let app = state.apps[id],
              case .unlocked = app.lock, policy.relockOnSwitch else { return }
        state.apps[id]?.lock = .locked
        out.append(.hideApp(app.ref))
        out.append(.record(.init(.relockOnSwitch, id)))
    }

    /// F-09.1: the Mac is unattended, so nothing that was proven before still counts.
    /// Every unlocked app locks, any prompt on screen is cancelled (a late success is then
    /// ignored), and the next privileged action needs a new Touch ID or password.
    /// A pause is left alone: it was authorised, is time-boxed, and resuming locks everything.
    private mutating func macLocked(_ trigger: MacLockTrigger, _ now: Date, _ out: inout [PolicyCommand]) {
        if let id = state.curtainApp {
            out.append(.record(.init(.lockAbandoned, id, ["reason": trigger.rawValue])))
            collapseCurtain(&out)
        }
        for (requestID, action) in state.pendingPrivileged.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            out.append(.cancelAuthentication(requestID: requestID))
            out.append(.record(.init(.privilegedActionDenied, nil, ["action": action.logName, "reason": trigger.rawValue])))
        }
        state.pendingPrivileged = [:]
        state.lastTrustedAuthAt = nil
        out.append(.endSettingsSession)
        guard !isPaused else { return }
        let type: SecurityEventType = trigger == .sleep ? .relockOnSleep : .relockOnScreenLock
        relockUnlocked(as: type, reason: trigger.rawValue, now, &out) { _, _ in true }
    }

    /// F-09.3: locks each unlocked app whose own idle timeout has passed.
    private mutating func idleReached(_ seconds: TimeInterval, _ now: Date, _ out: inout [PolicyCommand]) {
        if let shortest = state.policies.values.compactMap(\.idleTimeout).min(), seconds >= shortest {
            out.append(.endSettingsSession)
        }
        guard !isPaused else { return }
        let policies = state.policies
        relockUnlocked(as: .relockOnIdle, reason: "idle", now, &out) { id, unlockedAt in
            guard let timeout = policies[id]?.idleTimeout else { return false }
            // A finger on Touch ID is not keyboard or mouse input, so the idle time can
            // still be running from before the unlock. The unlock itself is activity.
            return min(seconds, now.timeIntervalSince(unlockedAt)) >= timeout
        }
    }

    private mutating func relockUnlocked(as type: SecurityEventType, reason: String, _ now: Date,
                                         _ out: inout [PolicyCommand],
                                         where shouldLock: (String, Date) -> Bool) {
        for id in state.apps.keys.sorted() {
            guard let app = state.apps[id], case .unlocked(let unlockedAt) = app.lock,
                  shouldLock(id, unlockedAt) else { continue }
            state.apps[id]?.lock = .locked
            state.lastUnattendedLockAt = now
            out.append(.hideApp(app.ref))
            out.append(.record(.init(type, id, ["reason": reason])))
        }
    }

    private mutating func authCompleted(_ requestID: UUID, _ outcome: AuthOutcome, _ now: Date, _ out: inout [PolicyCommand]) {
        if let action = state.pendingPrivileged.removeValue(forKey: requestID) {
            if outcome == .success {
                state.lastTrustedAuthAt = now
                out.append(.record(.init(.privilegedActionAuthorised, nil, ["action": action.logName])))
                perform(action, now, &out)
            } else {
                out.append(.record(.init(.privilegedActionDenied, nil, ["action": action.logName, "outcome": "\(outcome)"])))
            }
            return
        }
        guard let entry = state.apps.first(where: { $0.value.lock == .authenticating(requestID: requestID) }) else {
            return // stale or cancelled request
        }
        let id = entry.key, app = entry.value
        switch outcome {
        case .success:
            state.apps[id]?.lock = .unlocked(at: now)
            state.apps[id]?.consecutiveFailures = 0
            state.lastTrustedAuthAt = now
            if state.curtainApp == id {
                out.append(.dismissCurtain)
                out.append(.cancelTimer(.cardTimeout))
                state.curtainApp = nil
                    }
            out.append(.unhideAndActivate(app.ref))
            out.append(.record(.init(.authSucceeded, id)))
            out.append(.record(.init(.unlockGranted, id)))
        case .failed:
            let failures = app.consecutiveFailures + 1
            state.apps[id]?.consecutiveFailures = failures
            state.apps[id]?.lock = .locked
            if state.curtainApp == id {
                out.append(.updateCard(.failed(attempts: failures)))
                out.append(.scheduleTimer(.cardTimeout, at: now.addingTimeInterval(Self.lockCardTimeout)))
            }
            out.append(.record(.init(.authFailed, id, ["failureCount": "\(failures)"])))
        case .cancelled:
            state.apps[id]?.lock = .locked
            if state.curtainApp == id {
                out.append(.updateCard(.cancelled))
                out.append(.scheduleTimer(.cardTimeout, at: now.addingTimeInterval(Self.lockCardTimeout)))
            }
            out.append(.record(.init(.authCancelled, id)))
        }
    }

    private mutating func perform(_ action: PrivilegedAction, _ now: Date, _ out: inout [PolicyCommand]) {
        switch action {
        case .pause(let duration):
            collapseCurtain(&out)
            let until: Date?
            switch duration {
            case .minutes(let minutes): until = now.addingTimeInterval(TimeInterval(minutes * 60))
            case .untilNextLogin: until = nil
            }
            state.mode = .paused(until: until)
            out.append(.persistMode(state.mode))
            if let until { out.append(.scheduleTimer(.pauseEnd, at: until)) }
            out.append(.record(.init(.protectionPaused, nil, ["durationSeconds": until.map { "\(Int($0.timeIntervalSince(now)))" } ?? "untilLogin"])))
        case .resume:
            resume(&out)
        case .delist(let id):
            out.append(.record(.init(.appDelisted, id)))
        case .disableLaunchAtLogin:
            out.append(.record(.init(.loginItemDisabled, nil, ["reason": "settings"])))
        case .editSettings, .quit, .installUpdate:
            break
        case .reset:
            collapseCurtain(&out)
        }
        out.append(.performPrivilegedAction(action))
    }

    // MARK: - Helpers

    private func isProtected(_ bundleIdentifier: String) -> Bool {
        state.policies[bundleIdentifier] != nil && !NonLockableApps.contains(bundleIdentifier)
    }

    private mutating func track(_ ref: AppRef, lock: AppLockState) {
        state.apps[ref.bundleIdentifier] = AppRuntime(ref: ref, lock: lock)
    }

    private mutating func beginAuthentication(for ref: AppRef, _ now: Date, _ out: inout [PolicyCommand]) {
        let requestID = makeID()
        state.apps[ref.bundleIdentifier]?.lock = .authenticating(requestID: requestID)
        out.append(.updateCard(.authenticating))
        out.append(.requestAuthentication(requestID: requestID,
                                          purpose: .unlockApp(bundleIdentifier: ref.bundleIdentifier),
                                          reason: "unlock \(ref.displayName)"))
        out.append(.scheduleTimer(.cardTimeout, at: now.addingTimeInterval(Self.lockCardTimeout)))
    }

    /// Removes the curtain without unlocking anything (F-05.1): any pending
    /// authentication is cancelled and the app is hidden again.
    private mutating func collapseCurtain(_ out: inout [PolicyCommand]) {
        guard let id = state.curtainApp else { return }
        if let app = state.apps[id] {
            if case .authenticating(let requestID) = app.lock {
                out.append(.cancelAuthentication(requestID: requestID))
                state.apps[id]?.lock = .locked
            }
            out.append(.hideApp(app.ref))
        }
        out.append(.dismissCurtain)
        out.append(.cancelTimer(.cardTimeout))
        state.curtainApp = nil
    }

    /// Another protected app took over the lock card. The previous app stays hidden
    /// and locked; the record says why its pending unlock ended.
    private mutating func abandonCurtain(of id: String, _ out: inout [PolicyCommand]) {
        out.append(.record(.init(.lockAbandoned, id, ["reason": "otherAppSelected"])))
        collapseCurtain(&out)
    }

    private mutating func resume(_ out: inout [PolicyCommand]) {
        state.mode = .active
        out.append(.persistMode(.active))
        out.append(.cancelTimer(.pauseEnd))
        // Anything used during the pause is locked again.
        for id in state.apps.keys.sorted() {
            guard let app = state.apps[id] else { continue }
            state.apps[id]?.lock = .locked
            out.append(.hideApp(app.ref))
        }
        out.append(.record(.init(.protectionResumed)))
    }
}

extension PrivilegedAction {
    /// Never satisfied by an authentication from the last 30 seconds: ask every time.
    var needsFreshAuth: Bool { [.reset, .installUpdate, .quit, .disableLaunchAtLogin].contains(self) }

    var logName: String {
        switch self {
        case .quit: "quit"
        case .pause: "pause"
        case .resume: "resume"
        case .delist: "delist"
        case .disableLaunchAtLogin: "disableLaunchAtLogin"
        case .editSettings: "editSettings"
        case .installUpdate: "installUpdate"
        case .reset: "reset"
        }
    }

    var authReason: String {
        switch self {
        case .quit: "quit CahVeil"
        case .pause: "pause CahVeil protection"
        case .resume: "resume CahVeil protection"
        case .delist: "remove an app from CahVeil protection"
        case .disableLaunchAtLogin: "stop opening CahVeil at login"
        case .editSettings: "change CahVeil security settings"
        case .installUpdate: "restart CahVeil and install the update"
        case .reset: "erase all CahVeil settings and start over"
        }
    }
}
