import Foundation

// Types for the Security Policy Engine (ARCHITECTURE §3, DATA-MODELS §3).
// 0.1 scope: per-app lock state machine, privileged actions, pause, emergency recovery.
// Everything here is plain data so the engine stays pure and testable.

/// A running application as the engine sees it.
struct AppRef: Hashable, Sendable {
    let bundleIdentifier: String
    let pid: Int32
    let displayName: String
    /// `NSApplication.ActivationPolicy.regular`: a normal app with a Dock icon.
    /// Background agents (for example the Touch ID dialog host) are not regular
    /// and must never cancel a pending authentication.
    let isRegular: Bool

    init(bundleIdentifier: String, pid: Int32, displayName: String, isRegular: Bool = true) {
        self.bundleIdentifier = bundleIdentifier
        self.pid = pid
        self.displayName = displayName
        self.isRegular = isRegular
    }
}

/// The resolved policy for one protected application. In 0.1 this comes straight
/// from `ProtectedApplication`; from 0.2 it is produced by the PolicyResolver.
struct AppPolicy: Equatable, Sendable {
    let bundleIdentifier: String
    var displayName: String
    var appearance: PrivacyMode
    var relockOnSwitch: Bool
}

enum AppLockState: Equatable, Sendable {
    case locked
    case authenticating(requestID: UUID)
    case unlocked(at: Date)
}

struct AppRuntime: Equatable, Sendable {
    var ref: AppRef
    var lock: AppLockState
    var consecutiveFailures: Int = 0
}

enum ProtectionMode: Equatable, Sendable {
    case active
    /// `until == nil` means "until next login": it is not persisted across launches.
    case paused(until: Date?)
}

enum DegradedReason: String, Equatable, Sendable {
    case shieldUnavailable
}

enum PauseDuration: Equatable, Sendable, Hashable {
    case minutes(Int)
    case untilNextLogin
}

enum PrivilegedAction: Equatable, Sendable, Hashable {
    case quit
    case pause(PauseDuration)
    case resume
    case delist(bundleIdentifier: String)
    case editSettings
    /// Erase every CahVeil setting, the event history and its permissions, then start
    /// afresh. Always needs a fresh Touch ID or password, never a recent one.
    case reset
}

enum AuthPurpose: Equatable, Sendable {
    case unlockApp(bundleIdentifier: String)
    case privileged(PrivilegedAction)
}

enum AuthOutcome: Equatable, Sendable {
    case success
    case failed
    case cancelled
}

enum TimerID: Hashable, Sendable {
    case pauseEnd
    case cardTimeout
}

/// What the lock card should tell the user.
enum CardStatus: Equatable, Sendable {
    case authenticating
    case failed(attempts: Int)
    case cancelled
}

enum PolicyEvent: Equatable, Sendable {
    case configurationChanged([AppPolicy])
    case startupScan([AppRef])
    case appLaunched(AppRef)
    case appActivated(AppRef)
    case appDeactivated(AppRef)
    case appTerminated(bundleIdentifier: String)
    /// A protected app lost its last window but its process stayed alive (Cmd+Q in Messages).
    case appWindowsClosed(bundleIdentifier: String)
    /// The user pressed "Unlock" on the lock card.
    case unlockRequested(bundleIdentifier: String)
    case authCompleted(requestID: UUID, outcome: AuthOutcome)
    case emergencyRecoveryRequested
    /// The user pressed Cancel / Esc on the lock card.
    case lockCardDismissed
    case privilegedActionRequested(PrivilegedAction)
    case timerFired(TimerID)
    case shieldFailed(bundleIdentifier: String)
}

enum SecurityEventType: String, Sendable {
    case lockShown, lockReasserted, lockAbandoned, unlockGranted, lockCardTimedOut
    case appLaunchedProtected, startupScanLocked, unlockClearedOnQuit
    case relockOnSwitch, emergencyRecoveryUsed
    case authSucceeded, authFailed, authCancelled
    case privilegedActionAuthorised, privilegedActionDenied
    case protectionPaused, protectionResumed, appDelisted, settingsChanged
    case degradedEntered, degradedCleared, nonLockableIgnored
    case logErased
}

struct SecurityEventRecord: Equatable, Sendable {
    let type: SecurityEventType
    let bundleIdentifier: String?
    let details: [String: String]

    init(_ type: SecurityEventType, _ bundleIdentifier: String? = nil, _ details: [String: String] = [:]) {
        self.type = type
        self.bundleIdentifier = bundleIdentifier
        self.details = details
    }
}

enum PolicyCommand: Equatable, Sendable {
    case hideApp(AppRef)
    case unhideAndActivate(AppRef)
    case presentCurtain(AppRef, appearance: PrivacyMode)
    case updateCard(CardStatus)
    case dismissCurtain
    /// Bring the lock card back to the front and make CahVeil the active app.
    case focusLockCard
    case requestAuthentication(requestID: UUID, purpose: AuthPurpose, reason: String)
    case cancelAuthentication(requestID: UUID)
    case performPrivilegedAction(PrivilegedAction)
    case scheduleTimer(TimerID, at: Date)
    case cancelTimer(TimerID)
    case record(SecurityEventRecord)
    case setDegraded(DegradedReason?)
    case persistMode(ProtectionMode)
}
