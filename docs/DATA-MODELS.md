# CahVeil data models

Project version **0.1.0** · Planning document. Swift below is a specification, not compiled code. Types are `Codable`, `Equatable` and `Sendable` unless noted.

## 1. Overview

```
Configuration (persisted, config.json)          Runtime (memory)                 Records (persisted)
┌───────────────────────────────┐        ┌──────────────────────────┐      ┌─────────────────────┐
│ ConfigurationDocument v2      │        │ PolicyState              │      │ SecurityEvent        │
│  ├ GlobalProfile              │ ─────▶ │  ├ ProtectionMode        │ ───▶ │ IntruderSnapshot     │
│  │   ├ basePreset             │resolve │  ├ [bundleID: AppRuntime]│      │  (encrypted image)   │
│  │   └ PolicySettings         │        │  ├ pendingPrivileged     │      └─────────────────────┘
│  ├ [ProtectedApplication]     │        │  └ timers                │
│  │   └ AppPolicyOverride      │        └──────────────────────────┘
│  ├ [TemporaryException]       │
│  ├ AppPreferences             │        EffectivePolicy = resolve(preset, profile, override,
│  └ PersistedRuntime           │                                  schedule, exception, now)
└───────────────────────────────┘
```

## 2. Policy model

```swift
enum SecurityPreset: String, Codable, CaseIterable { case home, office, strictPrivacy }

/// Every policy field. In GlobalProfile all fields are set; in AppPolicyOverride
/// each field is optional and nil means "inherit".
struct PolicySettings: Codable, Equatable {
    var switchAwayRule: SwitchAwayRule          // F-09.4
    var idleTimeout: Duration?                  // nil = never
    var relockOnSleepOrScreenLock: Bool         // F-09.1/09.5
    var reauthInterval: Duration?               // F-09.6, nil = never
    var authMethods: AuthMethodSet              // F-04.6
    var privacyAppearance: PrivacyMode          // minimal (Card only) | maximum (Blackout); legacy "balanced" loads as minimal
    var schedule: Schedule                      // F-08
    var networkCondition: NetworkCondition?     // F-08.6 (0.5)
    var maxExceptionDuration: Duration?         // nil = exceptions not allowed
    var allowExperimentalFace: Bool             // F-15
    var hideAllOnWake: Bool                     // F-09.2
}

enum SwitchAwayRule: Codable, Equatable {
    case immediately
    case afterGrace(Duration)                   // 10 s … 10 min
    case never
}

struct AuthMethodSet: OptionSet, Codable {      // trusted methods only
    static let touchID         = AuthMethodSet(rawValue: 1 << 0)
    static let macPassword     = AuthMethodSet(rawValue: 1 << 1)
    static let appPassword     = AuthMethodSet(rawValue: 1 << 2)   // 0.4
    let rawValue: Int
}

struct GlobalProfile: Codable, Equatable {
    var basePreset: SecurityPreset              // what "Reset to preset" restores
    var settings: PolicySettings
    var isCustomised: Bool { settings != Presets.values(for: basePreset) }
}

/// Same fields as PolicySettings, all optional.
struct AppPolicyOverride: Codable, Equatable {
    var switchAwayRule: SwitchAwayRule?
    var idleTimeout: Duration??                 // .some(nil) = explicitly "never"
    var relockOnSleepOrScreenLock: Bool?
    var reauthInterval: Duration??
    var authMethods: AuthMethodSet?
    var privacyAppearance: PrivacyMode?
    var schedule: Schedule?
    var networkCondition: NetworkCondition??
    var maxExceptionDuration: Duration??
    var allowExperimentalFace: Bool?
    var hideAllOnWake: Bool?
    var isEmpty: Bool { self == AppPolicyOverride() }
}

/// Output of PolicyResolver. Never persisted.
struct EffectivePolicy: Equatable {
    let bundleIdentifier: String
    let settings: PolicySettings
    let isProtectedNow: Bool                    // schedule/network/exception applied
    let activeException: TemporaryException?
    let sources: [PolicyField: PolicySource]    // for "from Office profile" labels
}

enum PolicySource: String { case preset, profile, appOverride, schedule, exception, failClosed }
```

**Resolution rules:** apply preset values, then global edits, then non-nil override fields. If the schedule or network condition cannot be evaluated, `isProtectedNow = true` and the source is `failClosed`. Strict preset clamps: `allowExperimentalFace = false`, `maxExceptionDuration = nil`, `relockOnSleepOrScreenLock = true` (an override cannot loosen these while the global preset is Strict).

### Schedules and network

```swift
struct Schedule: Codable, Equatable {
    enum Mode: String, Codable { case always, onlyDuring, exceptDuring }
    var mode: Mode = .always
    var windows: [WeeklyWindow] = []
}

struct WeeklyWindow: Codable, Equatable {
    var weekdays: Set<Int>                      // 1 = Sunday … 7 = Saturday (Calendar)
    var start: TimeOfDay                        // local wall-clock time
    var end: TimeOfDay                          // end < start means "crosses midnight"
}

struct TimeOfDay: Codable, Equatable, Comparable { var hour: Int; var minute: Int }

struct NetworkCondition: Codable, Equatable {   // 0.5
    var trustedSSIDs: [String]
    var relaxedIdleTimeout: Duration            // the only thing trust may relax
}
```

## 3. Engine state, events and commands

```swift
struct PolicyState: Equatable {
    var mode: ProtectionMode
    var apps: [String: AppRuntime]              // keyed by bundle ID
    var pendingPrivileged: PendingPrivilegedAction?
    var lastTrustedAuthAt: Date?                // F-04.2 freshness window
    var timers: [TimerID: Date]
}

enum ProtectionMode: Equatable {
    case active
    case paused(until: Date?)                   // nil = until next login
    case quickLocked                            // transient; returns to active once all apps locked
    case degraded(DegradedReason, underlying: ProtectionModeBase)
    case safeMode                               // F-10.7 crash-loop guard
}

enum DegradedReason: String, Codable { case shieldUnavailable, agentDisabled, configIntegrityFailed, accessibilityMissing }

struct AppRuntime: Equatable {
    var lock: AppLockState
    var pid: pid_t?
    var consecutiveFailures: Int                // reset on success or new lock
    var snapshotTakenThisLock: Bool
    var lastUnlockAt: Date?
}

enum AppLockState: Equatable {
    case notRunning
    case outOfSchedule                          // protected, but not right now
    case locked(since: Date, reason: LockReason)
    case authenticating(requestID: UUID, since: Date)
    case unlocked(at: Date, expiresAt: Date?)   // expiresAt from reauthInterval
    case grace(until: Date)                     // switched away, still inside grace
    case exempt(until: Date)
}

enum LockReason: String, Codable {
    case launch, activation, switchAway, idle, sleep, screenLock, reauthInterval,
         quickLock, startupScan, scheduleEntered, exceptionExpired, quitDetected, failClosed
}

enum PolicyEvent: Equatable {
    case appLaunched(AppRef), appActivated(AppRef), appDeactivated(AppRef)
    case appTerminated(AppRef), appWindowsClosed(AppRef)
    case authSucceeded(requestID: UUID, method: AuthMethod)
    case authFailed(requestID: UUID, method: AuthMethod)
    case authCancelled(requestID: UUID)
    case systemWillSleep, systemDidWake, screenLocked, screenUnlocked, sessionResigned
    case idleThresholdReached(seconds: TimeInterval)
    case timerFired(TimerID)
    case quickLockRequested, emergencyRecoveryRequested
    case privilegedActionRequested(PrivilegedAction)
    case policyChanged, exceptionGranted(TemporaryException), networkChanged(ssid: String?)
    case shieldFailed(AppRef, reason: String), agentStatusChanged(AgentStatus)
    case startupScan([AppRef])
}

struct AppRef: Equatable { let bundleIdentifier: String; let pid: pid_t; let teamID: String? }

enum PolicyCommand: Equatable {
    case hideApp(AppRef), unhideAndActivate(AppRef), terminateApp(AppRef, force: Bool)
    case presentCurtain(AppRef, appearance: PrivacyMode), dismissCurtain(collapseOnly: Bool)
    case requestAuthentication(UUID, AppRef?, methods: AuthMethodSet, purpose: AuthPurpose)
    case cancelAuthentication(UUID)
    case performPrivilegedAction(PrivilegedAction)
    case captureIntruderSnapshot(AppRef, failureCount: Int)
    case recordEvent(SecurityEvent)
    case scheduleTimer(TimerID, at: Date), cancelTimer(TimerID)
    case showDegradedBanner(DegradedReason?), persistRuntime
}

enum AuthPurpose: Equatable { case unlockApp, privileged(PrivilegedAction) }

enum PrivilegedAction: String, Codable {
    case quit, pause, resume, delistApp, editSettings, viewEvidence, deleteEvidence,
         eraseLog, exportLog, disableAgent, disableLaunchAtLogin, grantException, uninstall
}

enum TimerID: Hashable { case grace(String), reauth(String), pauseEnd, exceptionEnd(UUID),
                         scheduleBoundary, cardTimeout, agentStatusCheck, retentionPurge }
```

## 4. Security events

```swift
struct SecurityEvent: Codable, Equatable, Identifiable {
    let id: UUID
    let timestamp: Date
    let type: SecurityEventType
    let bundleIdentifier: String?
    let appDisplayName: String?
    let outcome: Outcome                         // success | failure | info
    let details: [String: String]               // small, structured, allow-listed keys only
}

enum SecurityEventType: String, Codable {
    // lock lifecycle
    case lockShown, lockReasserted, lockAbandoned, unlockGranted, lockCardTimedOut
    case appLaunchedProtected, startupScanLocked, unlockClearedOnQuit, identityMismatch
    case relockOnSwitch, relockOnIdle, relockOnSleep, relockOnScreenLock, relockOnInterval
    case graceStarted, graceExpired, quickLockActivated, emergencyRecoveryUsed
    // authentication
    case authSucceeded, authFailed, authCancelled
    case privilegedActionAuthorised, privilegedActionDenied, passwordSet, passwordReset
    // configuration
    case protectionPaused, protectionResumed, appAdded, appDelisted, settingsChanged
    case profileChanged, overrideChanged, exceptionGranted, exceptionExpired, exceptionRevoked
    case scheduleEntered, scheduleExited, networkConditionChanged
    // health and recovery
    case loginItemEnabled, loginItemDisabled, quitForSessionEnd
    case appStarted, appQuitAuthorised, uncleanShutdownDetected, agentRegistered, agentDisabled
    case safeModeEntered, degradedEntered, degradedCleared, configIntegrityFailed, uninstalled
    // evidence
    case snapshotCaptured, snapshotSkipped, snapshotDeleted, snapshotsPurged, logErased
    // quit behaviour
    case appsHiddenOnQuit, appsClosedOnQuit, appCloseRefused
}
```

**Allow-listed detail keys:** `reason`, `method`, `failureCount`, `durationSeconds`, `action`, `outcome`, `freshAuth`, `preset`, `field`, `agentStatus`, `snapshotID`, `exitCode` (one list, `SecurityEventLog.allowedDetailKeys`). Anything else is dropped at write time. `outcome` is derived from `type` by the store, never passed in. The store (0.2, `Sources/CahVeil/Events/SecurityEventStore.swift`) persists the event types the 0.1 engine emits plus `logErased`; the other types join the enum with the features that emit them. Never: window titles, document names, message text, typed characters, SSIDs in clear (store a salted hash), images.

## 5. Configuration and evidence

```swift
struct ConfigurationDocument: Codable {
    static let currentSchema = 2
    var schemaVersion: Int
    var profile: GlobalProfile
    var applications: [ProtectedApplication]
    var exceptions: [TemporaryException]
    var preferences: AppPreferences
    var persistedRuntime: PersistedRuntime
}

struct ProtectedApplication: Codable, Equatable, Identifiable {
    var id: String { bundleIdentifier }
    let bundleIdentifier: String
    var displayName: String
    var teamIdentifier: String?                 // recorded at enrolment (F-03.5)
    var isEnabled: Bool
    var override: AppPolicyOverride
    var excludedWindowIdentifiers: [String]     // F-17
    var addedAt: Date
}

struct TemporaryException: Codable, Equatable, Identifiable {
    let id: UUID
    let bundleIdentifier: String
    let windowIdentifier: String?               // nil = whole app
    let grantedAt: Date
    let expiresAt: Date
}

struct AppPreferences: Codable, Equatable {
    var quickLockShortcut: KeyCombo?            // default ⌃⌥⌘L
    var quickLockHidesApps: Bool = true
    var quickLockNeutralApp: String? = "com.apple.finder"
    var emergencyShortcut: KeyCombo             // default ⌃⌥⇧⌘U
    var launchAtLogin: Bool = true
    var recoveryAgentEnabled: Bool = true
    var quitBehaviour: QuitBehaviour = .hide    // .hide | .close (F-18)
    var snapshots: SnapshotSettings = .init()
    var eventRetentionDays: Int = 90
    var labsFaceUnlock: Bool = false            // F-15
}

struct SnapshotSettings: Codable, Equatable {
    var enabled: Bool = false                   // opt-in
    var failureThreshold: Int = 3               // 2…10
    var retentionDays: Int = 7                  // 1…30
}

struct PersistedRuntime: Codable, Equatable {   // F-06.6: the only runtime state that survives relaunch
    var pausedUntil: Date?
    var pausedUntilNextLogin: Bool
    var failureCounters: [String: Int]
}

struct IntruderSnapshot: Codable, Identifiable {
    let id: UUID
    let capturedAt: Date
    let bundleIdentifier: String
    let appDisplayName: String
    let failureCount: Int
    let status: CaptureStatus                   // captured | skipped(reason)
    let fileName: String?                       // Evidence/<id>.cvle (AES-GCM sealed box)
}
```

## 6. Persistence and migration

**Layout** (`~/Library/Application Support/CahVeil/`):

| File | Format | Notes |
|---|---|---|
| `config.json` | `ConfigurationDocument` JSON + sibling `config.json.mac` (HMAC-SHA256 hex) | written atomically (`.atomic`), mode 0600 |
| `events.sqlite` | table `events(id TEXT PK, ts REAL, type TEXT, bundle TEXT, name TEXT, outcome TEXT, details TEXT)` with index on `ts` | WAL mode; purge by age and row count |
| `Evidence/<uuid>.cvle` | CryptoKit `AES.GCM.SealedBox.combined` | key `com.cahveil.evidence` in Keychain |
| `Evidence/index.json` | `[IntruderSnapshot]` | no image data |
| `running.marker` | empty file | created at start, removed on clean exit |

**Keychain items** (service `com.cahveil.app`, `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`): `config-hmac-key` (32 bytes), `evidence-key` (32 bytes), `app-password-verifier` (salt, iterations, derived key), `face-embeddings` (0.6, encrypted blob).

**Migration v1 → v2 (0.2):**

1. Read UserDefaults key `cahveil.protectedApplications` (current), else `cahvaultlock.protectedApplications` from the old `com.cahvaultlock.app` domain (already done at launch since the CahVeil rename), or `vaultlock.protectedApplications` (original VaultLock, if the old domain is readable). v1 shape: `bundleIdentifier, displayName, isEnabled, privacyMode, relockOnSwitch, excludedWindowIdentifiers`.
2. Create a Home profile. For each v1 app: copy fields; `privacyMode` → `override.privacyAppearance` if it differs from the profile; `relockOnSwitch == false` → `override.switchAwayRule = .never`.
3. Write `config.json` + MAC, verify by reading back, then remove the UserDefaults key. Record `settingsChanged(reason: "migratedFromV1")`.
4. Migration is idempotent and covered by tests T-MIG-*.

**Integrity:** on every load, verify the MAC. Mismatch or parse error → fail closed per F-02.3: keep the bundle IDs that can be parsed, apply Strict, show a banner offering "Review and re-save settings" (privileged).
