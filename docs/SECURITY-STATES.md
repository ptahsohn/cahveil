# CahVeil security-state diagrams

Project version **0.1.0** · Planning document. Diagrams use Mermaid (they render on GitHub and in most Markdown viewers). State and event names match [DATA-MODELS §3](DATA-MODELS.md#3-engine-state-events-and-commands). Only the Security Policy Engine performs these transitions.

## 1. Per-app lock lifecycle

```mermaid
stateDiagram-v2
    [*] --> NotRunning
    NotRunning --> Locked: appLaunched [protected now]
    NotRunning --> OutOfSchedule: appLaunched [schedule says not now]

    Locked --> Authenticating: activation attempt / hide + curtain + requestAuth
    Authenticating --> Unlocked: authSucceeded / dismiss curtain, unhide, activate
    Authenticating --> Locked: authFailed / count failure, maybe snapshot
    Authenticating --> Locked: authCancelled / card offers retry, curtain stays
    Authenticating --> Locked: user switched away, Not now or Esc / collapse curtain, stay hidden
    Authenticating --> Locked: emergencyRecovery or card timeout / collapse curtain, stay hidden

    Unlocked --> Grace: appDeactivated [rule afterGrace]
    Unlocked --> Locked: appDeactivated [rule immediately]
    Unlocked --> Locked: idle, sleep, screen lock, reauth interval, Quick Lock
    Unlocked --> Locked: appWindowsClosed (quit, process alive)
    Grace --> Unlocked: appActivated [before grace ends]
    Grace --> Locked: graceExpired, sleep, screen lock, idle, Quick Lock

    Locked --> Exempt: exceptionGranted [privileged]
    Unlocked --> Exempt: exceptionGranted [privileged]
    Exempt --> Locked: exception expired, Quick Lock, sleep, screen lock

    OutOfSchedule --> Locked: scheduleEntered
    Locked --> OutOfSchedule: scheduleExited [not on screen]

    Locked --> NotRunning: appTerminated
    Unlocked --> NotRunning: appTerminated
    Grace --> NotRunning: appTerminated
    Exempt --> NotRunning: appTerminated
    OutOfSchedule --> NotRunning: appTerminated
```

Invariants (tested in T-ENG-INV-*):

- I-1 While `Locked` or `Authenticating`, the app is hidden. The engine re-issues `hideApp` on every activation.
- I-2 `Unlocked` is reachable only from `Authenticating` via `authSucceeded` (or from `Grace` inside the window that a previous success opened).
- I-3 No transition out of `Locked` is caused by time passing alone, except `scheduleExited`.
- I-4 Emergency recovery, card timeout and cancel never lead to `Unlocked`.
- I-5 Sleep, screen lock and Quick Lock move every `Unlocked`, `Grace` and `Exempt` app to `Locked` in one event.
- I-6 Activations of other apps never change lock state. Hiding an app makes macOS activate another app, and some apps take focus straight back, so reacting to them caused a focus tug-of-war. The card stays until unlock, Not Now or the 60 s timeout; any activation of the locked app re-hides it and refocuses the card.

## 2. Global protection mode

```mermaid
stateDiagram-v2
    [*] --> Starting
    Starting --> Active: config valid, startup scan done
    Starting --> Degraded: config integrity failed / apply Strict
    Starting --> SafeMode: more than 5 relaunches in 2 min

    Active --> Paused: pause [privileged, time-boxed]
    Paused --> Active: resume [privileged] or pause expired
    Paused --> Active: sleep or screen lock [profile ends pause]
    Paused --> QuickLocked: Quick Lock (ends pause)

    Active --> QuickLocked: Quick Lock
    QuickLocked --> Active: all protected apps locked

    Active --> Degraded: shield unavailable, agent disabled, Accessibility missing
    Degraded --> Active: condition cleared
    Degraded --> QuickLocked: Quick Lock

    SafeMode --> Active: user authenticates and chooses Resume
    Active --> Stopping: quit [privileged]
    Paused --> Stopping: quit [privileged]
    Degraded --> Stopping: quit [privileged]
    Stopping --> [*]: hide or close apps, remove running marker, exit 0
```

In `Degraded`, protection still runs with whatever works (for example hide-only without a curtain). Degraded never means unprotected.

## 3. Authentication attempt and intruder snapshot

```mermaid
stateDiagram-v2
    [*] --> Requested: requestAuthentication
    Requested --> Evaluating: provider started
    Evaluating --> Succeeded: success
    Evaluating --> Failed: authFailed
    Evaluating --> Cancelled: user or system cancel

    Succeeded --> [*]: reset failure counter, record authSucceeded

    Failed --> CountCheck: failures += 1, record authFailed
    CountCheck --> Requested: failures below threshold [user retries]
    CountCheck --> Snapshot: failures reach threshold and snapshots enabled and none this lock
    CountCheck --> Backoff: CVL password and failures at least 5
    Snapshot --> Requested: capture attempted, record captured or skipped
    Backoff --> Requested: delay elapsed (30 s doubling to 15 min)

    Cancelled --> [*]: record authCancelled, no count
```

Notes:

- Snapshot capture runs asynchronously; authentication never waits for the camera.
- One `authFailed` from LocalAuthentication can include several Touch ID tries inside the system dialog.

## 4. Privileged action

```mermaid
stateDiagram-v2
    [*] --> Requested: privilegedActionRequested
    Requested --> Performing: trusted auth within last 30 s
    Requested --> Authenticating: no fresh trusted auth
    Authenticating --> Performing: authSucceeded with trusted method
    Authenticating --> Denied: failed or cancelled
    Authenticating --> Denied: face method (never trusted)
    Performing --> [*]: performPrivilegedAction, record authorised
    Denied --> [*]: record privilegedActionDenied
```

## 5. Process lifecycle and recovery agent

```mermaid
stateDiagram-v2
    [*] --> Launched: login (RunAtLoad) or user opens app
    Launched --> CheckMarker
    CheckMarker --> Unclean: running.marker exists
    CheckMarker --> Clean: no marker
    Unclean --> Running: record uncleanShutdownDetected, create marker, startup scan
    Clean --> Running: create marker, startup scan

    Running --> CleanExit: authenticated quit or uninstall
    Running --> AbnormalExit: crash, kill, force quit
    CleanExit --> Dormant: remove marker, exit 0, launchd does not relaunch
    AbnormalExit --> Launched: launchd KeepAlive relaunch
    AbnormalExit --> Unprotected: agent disabled by user or admin

    Dormant --> Launched: next login or user opens app
    Unprotected --> Launched: next manual launch, records agentDisabled
```

`Unprotected` is the honest limit of tamper resistance: if someone with enough access disables the agent and kills the app, protection stops until the next launch, which then reports what it found.

## 6. Lock and unlock sequence

```mermaid
sequenceDiagram
    participant U as User
    participant WS as WorkspaceMonitor
    participant E as PolicyEngine
    participant AC as AppController
    participant SH as PrivacyShieldService
    participant AU as AuthenticationService
    participant LOG as SecurityEventStore

    U->>WS: Clicks WhatsApp in Dock
    WS->>E: appActivated(WhatsApp)
    E-->>AC: hideApp(WhatsApp)
    E-->>SH: presentCurtain(WhatsApp, minimal)
    E-->>AU: requestAuthentication(id, WhatsApp, TouchID or Mac pwd)
    E-->>LOG: recordEvent(lockShown)
    AU->>U: Touch ID prompt
    U->>AU: Fingerprint
    AU->>E: authSucceeded(id, touchID)
    E-->>SH: dismissCurtain
    E-->>AC: unhideAndActivate(WhatsApp)
    E-->>LOG: recordEvent(unlockGranted)
    E-->>E: scheduleTimer(reauth WhatsApp) if policy has one
```

## 7. Policy resolution

```mermaid
flowchart TD
    A[Preset defaults] --> B[Apply global profile edits]
    B --> C{App override field set?}
    C -- yes --> D[Use override value]
    C -- no --> E[Inherit profile value]
    D --> F[Strict clamps]
    E --> F
    F --> G{Schedule evaluable?}
    G -- no --> P[Protected now, source failClosed]
    G -- yes --> H{Inside protected window?}
    H -- no --> O[Out of schedule]
    H -- yes --> I{Active exception?}
    I -- yes --> X[Exempt until expiry]
    I -- no --> P2[Protected now]
```
