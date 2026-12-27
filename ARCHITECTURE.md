# CahVeil architecture

Revision 2 · planning baseline for the 0.1 → 0.6 roadmap · project version **0.1.0**

Companion documents:

- [docs/ROADMAP.md](docs/ROADMAP.md): combined roadmap and settled decisions
- [docs/FEATURE-SPECS.md](docs/FEATURE-SPECS.md): feature specifications F-01 to F-18
- [docs/DATA-MODELS.md](docs/DATA-MODELS.md): data models, storage and migration
- [docs/SECURITY-STATES.md](docs/SECURITY-STATES.md): security-state diagrams
- [docs/TEST-PLAN.md](docs/TEST-PLAN.md): test plan and release gates
- [REVIEW.md](REVIEW.md): the code review that motivated this revision

## 1. What CahVeil is, and is not

CahVeil is a menu-bar utility (`LSUIElement`) that keeps selected macOS applications private until the Mac's owner authenticates. It combines four ideas into one product:

1. **Policy-based protection:** one engine decides when each app locks.
2. **Recovery:** protection comes back after restarts, crashes and kills.
3. **Audit history:** a local, content-free record of security events.
4. **Optional intruder evidence:** an opt-in still photo after repeated failed attempts.

CahVeil is a **privacy layer, not OS-enforced access control**. It runs as an ordinary user process. It does not claim resistance to an administrator, root, a debugger, a hostile process running as the same user, or someone who boots another system. Product copy must say "privacy protection" and "tamper resistance", never "secure", "unbreakable" or "tamper-proof", until the bypass suite in [TEST-PLAN §5](docs/TEST-PLAN.md#5-adversarial-bypass-suite) passes on the target macOS versions.

## 2. Layered structure

```
┌────────────────────────────────────────────────────────────────────┐
│ Presentation: Menu bar · Settings · Lock card · History · Onboarding│
└──────────────┬─────────────────────────────────────────────────────┘
               │ user intents (pause, quick lock, edit policy…)
┌──────────────▼─────────────────────────────────────────────────────┐
│ A. Configuration: Global profile (preset) · Per-app overrides ·    │
│    Protected applications · Temporary exceptions                   │
└──────────────┬─────────────────────────────────────────────────────┘
               │ EffectivePolicy (resolved per app)
┌──────────────▼─────────────────────────────────────────────────────┐
│ B. Security Policy Engine  (single decision-maker, pure reducer)   │
│    inputs: PolicyEvent   state: PolicyState   outputs: [Command]   │
└───┬───────────────┬───────────────┬───────────────┬────────────────┘
    │               │               │               │
┌───▼─────────┐ ┌───▼──────────┐ ┌──▼───────────┐ ┌─▼───────────────┐
│ C1 Auth     │ │ C2 Privacy   │ │ C3 Recovery  │ │ C4 Security     │
│ Touch ID ·  │ │ Shield       │ │ Agent        │ │ Events          │
│ Mac pwd ·   │ │ curtain ·    │ │ LaunchAgent ·│ │ audit log ·     │
│ CVL pwd ·   │ │ window       │ │ health ·     │ │ snapshots ·     │
│ face (exp.) │ │ shields ·    │ │ unclean exit │ │ retention       │
│             │ │ notif. exp.  │ │              │ │                 │
└───┬─────────┘ └───┬──────────┘ └──┬───────────┘ └─┬───────────────┘
    │               │               │               │
┌───▼───────────────▼───────────────▼───────────────▼────────────────┐
│ Signal sources (adapters): NSWorkspace · idle · sleep/wake ·        │
│ screen lock · hotkeys · Accessibility · clock · network             │
└──────────────┬─────────────────────────────────────────────────────┘
               │
┌──────────────▼─────────────────────────────────────────────────────┐
│ D. Protected applications: WhatsApp · Telegram · Messages · Photos │
│    · Notes · browsers · any other selected app                     │
└────────────────────────────────────────────────────────────────────┘
```

The rule that holds the design together: **services never decide on their own when to lock or unlock.** Signal sources turn system activity into `PolicyEvent`s. The engine turns events into `PolicyCommand`s. Services execute commands and report results back as events (for example `authSucceeded`).

## 3. Security Policy Engine

### 3.1 Shape

```swift
@MainActor
final class SecurityPolicyEngine {
    private(set) var state: PolicyState
    private let resolver: PolicyResolver          // A → EffectivePolicy
    func handle(_ event: PolicyEvent, at now: Date) -> [PolicyCommand]
}
```

- `handle` is **deterministic**: same state, event and time give the same commands. It has no side effects, does no I/O and never reads the system clock. That makes it unit-testable with table-driven tests.
- `PolicyRuntime` (thin, impure) owns the engine, feeds it events from adapters, executes commands through service protocols, and schedules timers the engine asks for (`scheduleTimer(id:at:)`).
- All event handling is serialised on the main actor. Commands from one event execute in order before the next event is processed.

### 3.2 Inputs, state, outputs

Full type definitions are in [DATA-MODELS §3](docs/DATA-MODELS.md#3-engine-state-events-and-commands). Summary:

| Inputs (`PolicyEvent`) | State (`PolicyState`) | Outputs (`PolicyCommand`) |
|---|---|---|
| appLaunched, appActivated, appDeactivated, appTerminated, appWindowsClosed | global `ProtectionMode` (active, paused, quickLocked, degraded) | lock(app, presentation) |
| authSucceeded, authFailed, authCancelled | per-app `AppLockState` (locked, authenticating, unlocked, grace, exempt, outOfSchedule) | requestAuthentication(app, methods, purpose) |
| systemWillSleep, systemDidWake, screenLocked, screenUnlocked, sessionResigned | consecutive failure counters | unlock(app) |
| idleThresholdReached, timerFired | active exceptions, pending timers | hideApp, unhideAndActivate, terminateApp |
| quickLockRequested, emergencyRecoveryRequested | pending privileged action | recordEvent(SecurityEvent) |
| privilegedActionRequested (quit, pause, delist, editSettings, viewEvidence, uninstall) | | captureIntruderSnapshot(app) |
| policyChanged, exceptionGranted, scheduleBoundary, networkChanged | | scheduleTimer, cancelTimer |
| shieldFailed, agentStatusChanged | | performPrivilegedAction, enterDegraded(reason) |

### 3.3 Decision rules (normative)

1. **Fail closed.** Any uncertainty (no window found, shield could not be drawn, schedule or network unknown, settings file unreadable or failing its integrity check) resolves to *locked*.
2. **Locked means hidden and covered.** A locked app is hidden (`NSRunningApplication.hide()`) and, while it is the target of an activation attempt, the curtain covers every display and CahVeil holds key focus. Window shields (F-17) are an addition for inactive apps, never a substitute.
3. **Unlocks are scoped and expire.** An unlock belongs to one app and one process session. It ends on: switch-away (if the rule says so), grace expiry, re-auth interval, Mac lock or sleep (if the rule says so), idle, Quick Lock, process exit, or the app quitting while its process stays alive.
4. **Privileged actions need fresh authentication** (within 30 seconds) with a trusted method: quit, pause, delist, editing security settings, viewing or deleting evidence, disabling the agent, uninstall. Face (experimental) never authorises privileged actions.
5. **Emergency recovery never unlocks.** It collapses the curtain and card so the user can reach the Mac, keeps protected apps hidden and locked, and records an event.
6. **The non-lockable list wins.** Finder, System Settings, Terminal, Activity Monitor, Console, loginwindow, SecurityAgent and CahVeil itself can never be protected.
7. **Every decision that changes protection writes a `SecurityEvent`.**

### 3.4 Policy resolution

`PolicyResolver` computes an `EffectivePolicy` for an app, field by field:

```
preset defaults → global profile edits → per-app override → schedule → temporary exception
```

A per-app override stores only the fields the user changed (`nil` means inherit). Schedules can only turn protection *off* inside their window when the user explicitly picked "protect only during…". Exceptions are time-boxed and are cleared by Quick Lock, sleep and screen lock. See [F-07](docs/FEATURE-SPECS.md#f-07-security-profiles-and-per-app-overrides).

## 4. Services

| Service | Responsibility | Replaces / evolves | Key APIs |
|---|---|---|---|
| `WorkspaceMonitor` | Launch, activate, deactivate, terminate, no-windows detection, startup scan | Observers inside `ProtectionCoordinator` | `NSWorkspace` notifications, `CGWindowListCopyWindowInfo` |
| `SystemStateMonitor` | Sleep, wake, screen lock, screen saver, session switch | new | `NSWorkspace.willSleep/didWake/sessionDidResignActive`, distributed `com.apple.screenIsLocked` |
| `IdleMonitor` | Idle seconds polling, threshold events | new | `CGEventSource.secondsSinceLastEventType(.combinedSessionState, …)` |
| `InputGuard` | Drops keys, clicks and scrolls aimed at a locked app's process (F-01.9) | new | Active `CGEventTap` at the annotated session tap, with watchdog fail-safes |
| `HotkeyService` | Quick Lock and emergency recovery shortcuts | new | Carbon `RegisterEventHotKey` (no Accessibility permission needed) |
| `AuthenticationService` | Runs one auth request at a time through providers | `AuthenticationService` | `LAContext`, Keychain |
| ↳ `DeviceOwnerProvider` | Touch ID with Mac password fallback | current behaviour | `.deviceOwnerAuthentication` |
| ↳ `BiometricOnlyProvider` | Touch ID only | new | `.deviceOwnerAuthenticationWithBiometrics` |
| ↳ `AppPasswordProvider` | CahVeil password | new (0.4) | PBKDF2-SHA256 verifier in Keychain |
| ↳ `FaceProvider` | Experimental face match | new (0.6, flag) | Vision, Core ML, AVFoundation |
| `PrivacyShieldService` | Curtain on all displays, lock card, window shields, emergency collapse | `PrivacyShieldWindow`, `AuthenticationCardWindow` | `NSPanel` at `.screenSaver` level, `canJoinAllSpaces`, `sharingType = .none` |
| `WindowTracker` | Per-window geometry and identity, live updates | `WindowGeometryService` | Accessibility `AXObserver`, CGWindow fallback |
| `AppController` | Hide, unhide, activate, terminate apps | `ProtectionStore.hideSelectedRunningApplications` | `NSRunningApplication` |
| `RecoveryAgentService` | Register and monitor the LaunchAgent, clean-exit marker, unclean-shutdown detection | new | `SMAppService.agent(plistName:)`, `SMAppService.mainApp` |
| `SecurityEventStore` | Append, query, retention purge, erase-all | new | SQLite (or JSON Lines) in Application Support |
| `EvidenceVault` | Encrypted intruder snapshots | new (0.4) | `AVCaptureSession`, CryptoKit AES-GCM, Keychain |
| `ConfigurationStore` | Profile, overrides, protected apps, exceptions; versioned file with integrity check | `ProtectionStore` | JSON + HMAC-SHA256 (key in Keychain) |
| `NotificationPrivacyAdvisor` | Guidance and supported experiments | new (0.5) | System Settings deep links, Focus guidance |

Every service sits behind a protocol so the runtime can be tested with fakes ([TEST-PLAN §3](docs/TEST-PLAN.md#3-test-architecture)).

## 5. Lock and unlock flow

```
WhatsApp activated
  → WorkspaceMonitor emits appActivated(whatsapp)
  → engine: state[whatsapp] = locked → commands:
        hideApp(whatsapp)
        lock(whatsapp, presentation: .curtain)     // all displays, CVL takes key focus
        requestAuthentication(whatsapp, [.deviceOwner], .unlockApp)
        recordEvent(.lockShown)
  → AuthenticationService runs LAContext
  → authSucceeded(whatsapp)
  → engine: state[whatsapp] = unlocked(session, expiry rules) → commands:
        unlock(whatsapp) · unhideAndActivate(whatsapp) · recordEvent(.authSucceeded)
        scheduleTimer(reauth/grace if the policy has one)
```

If authentication fails three times in a row and snapshots are enabled, the engine also emits `captureIntruderSnapshot(whatsapp)`. If it is cancelled, the app stays hidden and locked and the curtain stays until the user switches away or uses emergency recovery.

## 6. Process lifecycle and recovery

- CahVeil registers itself as a LaunchAgent via `SMAppService.agent(plistName:)` with `RunAtLoad` and `KeepAlive = { SuccessfulExit = false }`. An authenticated quit exits with status 0 and is not relaunched. A crash or a kill exits non-zero or by signal and launchd relaunches it.
- On launch the app checks a **running marker** in Application Support. If the previous run did not remove it, it records `uncleanShutdownDetected` and re-locks every running protected app (startup scan).
- The app reads `SMAppService.status` at launch and on a timer. If the user disabled the background item (`requiresApproval`, `notRegistered`), it records `agentDisabled` and shows a degraded-state banner. It never tries to hide this from the user.
- **Uninstall** is a privileged action: authenticate, unregister the agent, optionally erase data, then quit. The README documents the manual path too.

## 7. Persistence

| Data | Location | Protection |
|---|---|---|
| Configuration (profile, overrides, apps, exceptions) | `~/Library/Application Support/CahVeil/config.json` | schema version, HMAC-SHA256 integrity tag; key in Keychain |
| Security events | `…/CahVeil/events.sqlite` | bounded retention (default 90 days, 10 000 rows); no message content |
| Intruder snapshots | `…/CahVeil/Evidence/*.cvle` | AES-GCM per file; key in Keychain `WhenUnlockedThisDeviceOnly`; 7-day retention |
| App password verifier | Keychain | PBKDF2-SHA256, 16-byte salt, ≥ 600 000 iterations |
| Face embeddings (experimental) | Keychain or encrypted file | never raw images |
| Running marker | `…/CahVeil/running.marker` | plain; existence only |

Details and the migration from the 0.1 UserDefaults key are in [DATA-MODELS §6](docs/DATA-MODELS.md#6-persistence-and-migration).

## 8. Permissions

| Permission | Needed for | Milestone | If denied |
|---|---|---|---|
| none | Activation monitoring, hide, curtain, Touch ID | 0.1 | n/a |
| Accessibility | Keyboard and mouse guard for locked apps (F-01.9, 0.1); per-window tracking and exclusions (0.5) | 0.1 | Hide and cover only; exit full screen as a fallback is unavailable too; Settings and menu show "Enable Full-Screen Protection" |
| Camera (`NSCameraUsageDescription`, `com.apple.security.device.camera` with hardened runtime) | Intruder snapshot, face prototype | 0.4 / 0.6 | Feature off; locking unaffected |
| Background item approval | Recovery agent, launch at login | 0.2 / 0.3 | Degraded banner; protection works while the app runs |
| Screen Recording | Not planned. Avoid. | n/a | n/a |

macOS ties privacy permissions to the code signature. With ad-hoc signing, a rebuild can require re-granting them. Developer ID signing removes this friction.

## 9. Threat model summary

| Actor | In scope | Mitigation |
|---|---|---|
| Casual snooper with the unlocked Mac in front of them | Yes | Curtain, hide, relock rules, Quick Lock |
| Snooper who tries obvious bypasses (Cmd+Tab, Dock, Mission Control, Cmd+N, menu bar, Spotlight, notifications) | Yes | Fail-closed engine, hide-on-lock, bypass suite |
| Snooper who quits or kills CahVeil | Partly | Authenticated quit, recovery agent, unclean-shutdown log, relock on relaunch |
| Snooper who edits the config file offline | Partly | HMAC integrity check → fail closed and log |
| Admin user, root, debugger, same-user malware | No | Documented limitation |
| Someone with the Mac password | No | They can authenticate; that is by design |

## 10. Module layout (target)

```
Sources/CahVeil/
  App/            CahVeilApp, AppDelegate, PolicyRuntime
  Policy/         SecurityPolicyEngine, PolicyState, PolicyEvent, PolicyCommand, PolicyResolver, Presets
  Configuration/  ConfigurationStore, GlobalProfile, AppPolicyOverride, ProtectedApplication, Schedule, TemporaryException
  Signals/        WorkspaceMonitor, SystemStateMonitor, IdleMonitor, HotkeyService, NetworkMonitor
  Auth/           AuthenticationService, providers, PasswordVerifier
  Shield/         PrivacyShieldService, CurtainWindow, LockCardWindow, WindowShield, WindowTracker
  Recovery/       RecoveryAgentService, RunningMarker
  Events/         SecurityEventStore, EvidenceVault, RetentionPolicy
  UI/             Settings tabs, History, Onboarding, MenuBar
Resources/
  LaunchAgents/   com.cahveil.app.agent.plist
Tests/CahVeilTests/
  Policy/  Configuration/  Events/  Runtime/  Fakes/
```

## 11. Mapping from today's code

| 0.1.0 file | Fate |
|---|---|
| `ProtectionCoordinator` | Becomes `PolicyRuntime`: routes events, executes commands. All decision logic moves to the engine. |
| `ProtectionStore` | Splits into `ConfigurationStore` (data) and `AppController` (hide/terminate). Its `isProtectionEnabled` is merged with the coordinator's into `PolicyState.mode`. |
| `AuthenticationService` | Kept; becomes a provider host. |
| `PrivacyShieldWindow` | Becomes `WindowShield` (0.5). The 0.1 lock uses the new `CurtainWindow`. |
| `AuthenticationCardWindow` | Becomes `LockCardWindow`, shown on top of the curtain, `sharingType = .none`. |
| `WindowGeometryService` | Becomes the CGWindow fallback inside `WindowTracker`. |
| `ProtectedApplication` | Gains `overrides: AppPolicyOverride` and code-identity fields; v1 data migrates. |
| `SettingsRootView` | Splits into tabs: Apps, Profile, Security, History, Recovery, About. |

## 12. Product decisions kept from revision 1

- Menu-bar first, no Dock icon.
- Protected-app selection is explicit; to use an app normally, delist it (now an authenticated action).
- Privacy appearance per app: Card only (default) or Blackout. The locked app is always hidden; only the CahVeil card shows.
- Quit confirmation offers to hide selected apps. With F-18 it can optionally terminate them instead. Hiding is not a security boundary after CahVeil exits; the recovery agent is the answer to "what if it exits".
- Biometric data never leaves LocalAuthentication. CahVeil never reads fingerprints.
- All data stays on the Mac. The only network calls are the update check and download (F-19), which can be switched off.
