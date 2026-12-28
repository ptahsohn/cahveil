# CahVeil feature specifications

Project version **0.1.0** · Planning document. Requirement IDs (for example `F-01.3`) are referenced by the test plan.

Conventions:

- **MUST / SHOULD / MAY** as in RFC 2119.
- "Engine" means the Security Policy Engine ([ARCHITECTURE §3](../ARCHITECTURE.md#3-security-policy-engine)). Features describe what the engine decides and what services execute; no service decides on its own.
- "Trusted method" means Touch ID, the Mac login password, or (from 0.4) the CahVeil password. Face is never a trusted method.
- Every spec lists the `SecurityEvent` types it writes ([DATA-MODELS §4](DATA-MODELS.md#4-security-events)).

| ID | Feature | Priority | Milestone |
|---|---|---|---|
| F-01 | Lock curtain and input blocking | P0 | 0.1 |
| F-02 | Fail closed | P0 | 0.1 |
| F-03 | Complete lifecycle triggers | P0 | 0.1 |
| F-04 | Privileged actions and credentials | P0 / P2 | 0.1 / 0.4 |
| F-05 | Safety net and emergency recovery | P0 | 0.1 |
| F-06 | Security Policy Engine | P1 | 0.1 → 0.2 |
| F-07 | Security profiles and per-app overrides | P1 | 0.2 |
| F-08 | Schedules and network conditions | P1 / P3 | 0.3 / 0.5 |
| F-09 | Automatic relock and per-app relock rules | P1 | 0.2 |
| F-10 | Recovery agent, launch at login, tamper resistance | P1 / P2 | 0.2 / 0.3 |
| F-11 | Security activity log | P2 | 0.2 / 0.3 |
| F-12 | Intruder snapshot | P2 | 0.4 |
| F-13 | Quick Lock shortcut | P1 | 0.3 |
| F-14 | Notification masking feasibility | P2 | 0.5 |
| F-15 | Face recognition research prototype | P3 | 0.6 |
| F-16 | Temporary exceptions | P3 | 0.5 |
| F-17 | Per-window shields and exclusions | P3 | 0.5 |
| F-18 | Close-on-quit protection | P3 | 0.5 |
| F-19 | Updates and What's New | P2 | 0.2 |

---

## F-01 Lock curtain and input blocking

**Problem (REVIEW items 1, 4, 5).** Today's shield is a non-activating panel over one window. The protected app stays frontmost, so typing, shortcuts, the menu bar and Cmd+N all work behind it, and content flashes before the shield appears.

**Requirements**

- F-01.1 When the engine locks an app that the user is trying to use, `AppController` MUST hide the app (`NSRunningApplication.hide()`) in the same run-loop turn as the activation event is handled.
- F-01.2 `PrivacyShieldService` MUST show **one lock card** owned by CahVeil, a non-activating panel at the pop-up level (101), tied to the Space it is shown on (swiping to another Space or the desktop closes the card and cover while the app stays hidden and locked and the keyboard guard stays on; reopening the app brings the card back on that Space; no card or cover may outlive the curtain), below the system Touch ID / password dialog (1000). The locked app stays hidden, and is unhidden and activated only after a successful unlock. The privacy mode chooses: Card only (default) = the card alone; Blackout = the card plus an opaque cover on every display just under the card (level 100). If the app cannot be hidden within 1.2 s the runtime MUST escalate to the opaque cover (fail closed). While the card is up the runtime MUST keep checking once a second: if the app shows itself again it is hidden again and covered; a cover added only as this fallback MUST come off once the app has stayed hidden with no window on screen for 3 checks in a row (a Blackout the user chose stays). The Space check also runs every second, so a card left behind on another Space closes even if the Space-change notification was missed or came while the card was settling. *(Added after the WhatsApp first-launch retest, 15 Dec.)* *(Revised again after the second hands-on test: blurring only the app's windows was dropped in favour of keeping the app hidden and showing only the card. The retired Balanced/Veil value loads as Card only.)* *(Revised after the first hands-on test: the full-screen blur plus a separate system dialog felt heavy and caused a blink when swiping Spaces.)*
- F-01.2a App unlocks MUST use **embedded Touch ID** (`LAAuthenticationView` inside the lock card, policy `.deviceOwnerAuthenticationWithBiometrics`). "Use Password", Touch ID lockout and Macs without Touch ID fall back to the system `.deviceOwnerAuthentication` dialog. The card MUST NOT take focus while a system dialog is showing.
- F-01.2b Escape MUST NOT dismiss the card. Only "Not Now", switching to another app, the emergency key or the 60 s timeout collapse it, and none of them unlocks.
- F-01.3 The lock card MUST become the key window without activating CahVeil (since macOS 14 a menu-bar app cannot take activation from the frontmost app), and take key focus back for about 1 s after it appears (hiding the app hands focus to another app). macOS cancels embedded Touch ID when the card loses focus, so Touch ID MUST restart whenever the card becomes key after a cancel, and whenever the user returns to the locked app. The card MUST NOT be stranded on another Space while macOS switches Spaces during the first 1.5 s. Hands-on finding: switching from Safari to a locked app needed a click on the card before Touch ID worked.
- F-01.4 If the protected app re-activates while locked (Dock click, Cmd+Tab, `open -a`, notification click), the engine MUST re-issue hide and keep the curtain. Repeat activations MUST NOT stack windows.
- F-01.5 New windows created by a locked app (Cmd+N, File > New) MUST NOT become visible, because the app stays hidden until unlock.
- F-01.6 Curtain and card MUST set `sharingType = .none` so they and the content behind them are excluded from screenshots and screen sharing where macOS honours it.
- F-01.7 After a successful unlock, the runtime MUST remove the curtain, unhide the app and activate it, in that order.
- F-01.9 **Keyboard and mouse guard.** macOS does not always hide an app (some full-screen windows, apps that unhide themselves). An active event tap (`InputGuard`) MUST drop every key, click and scroll whose target process is a locked app, whatever its window state. It needs the Accessibility permission (an active, filtering tap; a listen-only tap would need Input Monitoring instead). Fail-safes: only events aimed at a locked PID are dropped; the emergency key and events for CahVeil always pass; a tap disabled by macOS is re-enabled, but after 3 disables in 10 s it stays off; a 2 s watchdog removes the tap the moment Accessibility is revoked; the tap dies with the process. If a locked app is still on screen after 0.5 s, the runtime MUST show its card and cover every display (Blackout, under the card); if the guard is not running it MUST also take the app out of full screen through Accessibility and hide it again. Settings and the menu MUST offer "Enable Full-Screen Protection" while the guard is off. While the macOS password dialog is up the card MUST drop to a normal window level, so the dialog is on top. *(Added after the Sublime Text full-screen retest.)*
- F-01.10 **Locked apps left on screen in the background.** macOS ignores `hide()` for a full-screen app on a second display (that display keeps the app's Space on screen), so after relock on switch the app can stay visible while the user works on the other display. Every second, and 0.5 s after a failed hide, the runtime MUST check every locked app that does not have the lock card; if one is still on screen it MUST hide it again and cover each display its windows are on (an opaque, unshareable cover under the card level, on every Space of that display, reading "<App> is locked"). Touch ID MUST NOT start for it in the background; clicking the cover brings up the normal lock card. The cover MUST come off once the app has been off screen for 2 checks, at once when it is unlocked, quits, gets the card, or protection is paused, and with the emergency key. Without the keyboard guard the runtime MUST also take the app out of full screen and hide it. Any fail-closed blackout (F-01.9) MUST cover only the displays the locked app is showing on, never a display it is not on. Once a background cover is up the runtime MUST NOT keep calling `hide()` (each refused hide can bring the app forward); an activation that arrives within 1.5 s of CahVeil hiding the app, while the pointer is on a display the app is not showing on, is macOS answering that hide: the cover and keyboard guard stay, no card is shown, and focus goes back to the previous app. *(Found in the two-display bypass run over AirPlay and HDMI, 2026-12-21.)*
- F-01.8 If the user switches to a different, unprotected app while the card is showing, nothing changes: the protected app MUST stay hidden and locked and the card MUST stay, until unlock, Not Now or the card timeout. *(Revised: closing the card on every other-app activation caused a focus tug-of-war with apps that reclaim focus.)*

**Acceptance:** with WhatsApp protected and locked, none of the bypass cases B-01 to B-12 ([TEST-PLAN §5](TEST-PLAN.md#5-adversarial-bypass-suite)) shows WhatsApp content or delivers a keystroke to it.

**Events:** `lockShown`, `lockReasserted`, `unlockGranted`, `lockAbandoned`.

## F-02 Fail closed

**Problem (REVIEW item 2).** When `WindowGeometryService` returns nil, no shield and no card appear, and the app stays usable.

- F-02.1 The lock path MUST NOT depend on finding a window. Hide plus curtain works without geometry.
- F-02.2 If the curtain cannot be created (no screens reported, window server error), the engine MUST keep the app hidden, enter `degraded(.shieldUnavailable)`, show a menu-bar warning badge and record an event. The status MUST clear, with `degradedCleared`, once a lock card is drawn again.
- F-02.3 If configuration cannot be read or fails its integrity check, the engine MUST treat every previously protected bundle ID it can recover as protected with the **Strict** preset, and record `configIntegrityFailed`.
- F-02.4 If a schedule, network or exception rule cannot be evaluated, it MUST evaluate to "protect".

- F-02.5 The once-a-second checks (F-01.2, F-01.10) MUST wait until 0.5 s after CahVeil first asked for a hide before treating the app as refusing it. Repeated requests MUST NOT restart the wait, a cover already up is unaffected, and the 0.5 s check after each hide stays. With Card only, an app's content can therefore stay visible for up to about 0.5 s while macOS hides it.
- F-02.6 Every fallback cover MUST be logged as one `degradedEntered` (`hideFailed` or `backgroundHideFailed`) and one `degradedCleared` when it ends, with the reason: `appHidden`, `backgroundAppHidden`, `unlocked`, `dismissed` (Not Now, timeout, emergency key, another Space or app, Mac locked), `appQuit`, `cahveilQuit`, `cardShown` (the lock card took over a background cover), `paused` or `delisted`. A crash or force quit of CahVeil leaves the last one unpaired.

**Events:** `degradedEntered`, `degradedCleared`, `configIntegrityFailed`.

## F-03 Complete lifecycle triggers

- F-03.1 `WorkspaceMonitor` MUST emit `appLaunched` from `didLaunchApplicationNotification` and lock before the first window appears where possible (hide on launch).
- F-03.2 At CahVeil start, after configuration loads, it MUST scan running apps and lock every protected one that is not already authorised in this process session (there are none after a restart).
- F-03.3 On `didTerminateApplicationNotification` the engine MUST clear that app's unlock and counters.
- F-03.4 When a protected app deactivates and, 0.5 s later, is not hidden and has no on-screen windows (Messages or Mail after Cmd+Q), the monitor MUST emit `appWindowsClosed` and the engine MUST clear its unlock.
- F-03.5 Matching MUST use bundle ID. The model SHOULD record the app's code-signing Team ID at enrolment, and the monitor SHOULD log `identityMismatch` when a process with the same bundle ID has a different Team ID (renamed or re-signed copies).

**Events:** `appLaunchedProtected`, `startupScanLocked`, `unlockClearedOnQuit`, `identityMismatch`.

## F-04 Privileged actions and credentials

**Problem (REVIEW items 7, 8).** Pause, Delist and Quit need no authentication, and there are two disagreeing "protection enabled" flags.

**0.1**

- F-04.1 These actions are **privileged**: quit CahVeil, pause protection, delist an app, change any security setting (profile, overrides, relock rules, shortcuts, snapshot settings), view or delete evidence, disable the recovery agent, uninstall.
- F-04.2 A privileged action MUST require a trusted-method authentication completed within the last 30 seconds. Quit, restart to update (F-19.8) and reset MUST ask every time. One authentication covers one settings-window session until the window closes or 5 minutes pass, whichever is first.
- F-04.3 There MUST be one persisted protection mode (`PolicyState.mode`). The menu and Settings both read and write it through the engine.
- F-04.4 Pause MUST be time-boxed: 15 minutes, 1 hour, or until next login. Pause ends early on sleep or screen lock if the active profile says so.

**0.4**

- F-04.5 Users MAY set a **CahVeil password**. It is stored only as a PBKDF2-SHA256 verifier (random 16-byte salt, ≥ 600 000 iterations) in the Keychain. The plaintext is never written anywhere.
- F-04.6 Each app override MAY choose: Touch ID or Mac password (default) · Touch ID only · CahVeil password · Touch ID or CahVeil password.
- F-04.7 Recovery: if the CahVeil password is forgotten, the Mac login password (device-owner authentication) MUST be able to reset it. There is no other back door.
- F-04.8 Password attempts MUST be rate-limited: after 5 failures, 30 s delay, doubling up to 15 minutes.

**Events:** `privilegedActionAuthorised`, `privilegedActionDenied`, `protectionPaused`, `protectionResumed`, `appDelisted`, `settingsChanged`, `passwordSet`, `passwordReset`.

## F-05 Safety net and emergency recovery

- F-05.1 **Emergency recovery shortcut** (default ⌃⌥⇧⌘U, configurable) MUST collapse the curtain and card immediately. It MUST NOT unlock anything: protected apps stay hidden and locked. It records `emergencyRecoveryUsed`.
- F-05.2 **Non-lockable list:** Finder, System Settings, Terminal, Activity Monitor, Console, Keychain Access, loginwindow, SecurityAgent, CahVeil. The app picker MUST NOT offer them, and the engine MUST ignore them even if the config lists them.
- F-05.3 **Card timeout:** if the lock card has no interaction for 60 s, the curtain collapses, the app stays hidden and locked (same outcome as F-05.1).
- F-05.4 DEBUG builds MAY show a "Skip" button and a 10-second auto-dismiss. Release builds MUST NOT.
- F-05.5 The curtain MUST NOT block the emergency shortcut, the macOS force-quit window (⌥⌘⎋) or the login window.

**Events:** `emergencyRecoveryUsed`, `lockCardTimedOut`.

## F-06 Security Policy Engine

- F-06.1 The engine MUST be the only component that changes `AppLockState` or `ProtectionMode`.
- F-06.2 `handle(event, now)` MUST be pure: no I/O, no timers, no system clock, no singletons. Time comes in as `now`; timers go out as `scheduleTimer` commands.
- F-06.3 Given the same state, event and time, the engine MUST return the same commands (deterministic replay is a test fixture).
- F-06.4 The engine MUST follow the decision rules in [ARCHITECTURE §3.3](../ARCHITECTURE.md#33-decision-rules-normative).
- F-06.5 0.1 delivers the skeleton: the per-app state machine ([SECURITY-STATES §1](SECURITY-STATES.md#1-per-app-lock-lifecycle)), privileged actions, emergency recovery, and the current behaviour (relock on switch). 0.2 adds profiles, idle, sleep and relock rules.
- F-06.6 State that must survive a relaunch is limited to: protection mode with pause expiry, active exceptions with expiry, and failure counters. Unlocks never survive a relaunch.

## F-07 Security profiles and per-app overrides

**Decision D1:** one global profile, optional per-app overrides, three presets.

- F-07.1 The global profile is created from a preset. Editing any field marks it "Custom (based on Home)" and so on. "Reset to preset" restores the preset values.
- F-07.2 A per-app override stores only the fields the user changed. The UI MUST show inherited values in grey with the source ("from Office profile").
- F-07.3 Resolution order: preset → global edits → app override → schedule → exception ([ARCHITECTURE §3.4](../ARCHITECTURE.md#34-policy-resolution)).
- F-07.4 Changing the profile or an override is privileged (F-04.1). The change applies on the next engine event; currently unlocked apps keep their unlock until their (new) expiry rules end it.
- F-07.5 First launch defaults to **Home**.

**Preset values**

| Setting | Home | Office | Strict Privacy |
|---|---|---|---|
| Relock when switching away | After 60 s grace | Immediately | Immediately |
| Idle timeout | 5 min | 2 min | 1 min |
| Relock on sleep / wake | Yes | Yes | Yes |
| Relock when the Mac locks or the screen saver starts | Yes | Yes | Yes |
| Re-authenticate after | Never | 30 min | 15 min |
| Unlock grace period | 60 s | None | None |
| Quick Lock shortcut | Off | On | On |
| Temporary exceptions allowed | Up to 60 min | Up to 15 min | Not allowed |
| Authentication | Touch ID or Mac password | Touch ID or Mac password | Touch ID or Mac password (or CVL password, 0.4) |
| Privacy appearance | Card only | Card only | Blackout |
| Pause allowed | 15 min / 1 h / until login | 15 min / 1 h | 15 min |
| Face unlock (experimental) | Allowed if enabled | Allowed if enabled | Never |

Ptah's example override: WhatsApp with idle 1 min and schedule "weekdays 09:00 to 17:00"; Telegram with relock on switch On.

**Events:** `profileChanged`, `overrideChanged`.

## F-08 Schedules and network conditions

**Schedules (0.3)**

- F-08.1 A schedule is a set of weekly windows (`weekday`, `start`, `end`) in the Mac's current time zone, attached to the global profile or an app override.
- F-08.2 Mode "Protect only during these times" or "Protect except during these times". Default is "Always".
- F-08.3 The engine MUST receive `scheduleBoundary` events from timers the runtime sets for the next boundary, and MUST re-evaluate on wake, time-zone change and clock change (`NSSystemClockDidChange`, `NSSystemTimeZoneDidChange`).
- F-08.4 Entering a protected window locks the app (hide + lock on next activation). Leaving it moves the app to `outOfSchedule`; it does not unlock an app that is currently locked on screen until the user authenticates or switches away.
- F-08.5 Windows that cross midnight and DST changes MUST be handled (tests T-SCH-*).

**Network conditions (0.5)**

- F-08.6 An override MAY say "relax relock while on trusted Wi-Fi <name>" (for example a longer idle timeout). It MUST NOT disable authentication entirely.
- F-08.7 SSID access needs Location permission on recent macOS. If SSID cannot be read, the condition MUST evaluate as untrusted.
- F-08.8 The UI MUST state that a network name can be spoofed and is a convenience, not proof of safety.

**Events:** `scheduleEntered`, `scheduleExited`, `networkConditionChanged`.

## F-09 Automatic relock and per-app relock rules

**System triggers (0.2)**

- F-09.1 On `willSleep`, `screenIsLocked`, screen saver start and `sessionDidResignActive`, the engine MUST lock every unlocked app whose effective policy has "relock on sleep/lock" (all presets do), clear exceptions, and end pause if the profile says so.
  - As built (0.2): until profiles exist, this applies to every protected app and a pause is kept. Pending Touch ID or password prompts are cancelled, the settings session closes, and an earlier authentication no longer counts for quit, pause or delist.
- F-09.2 On wake and screen unlock, the engine MUST NOT unlock anything. Apps stay locked until the user authenticates. The Office and Strict presets also hide all protected apps on wake.
- F-09.3 `IdleMonitor` polls `CGEventSource.secondsSinceLastEventType` every 5 s and emits `idleThresholdReached(seconds)`. The engine locks each unlocked app whose idle timeout has passed.
  - As built (0.2): one timeout for all apps, 1 to 30 min or never, default 5 min (Home). The engine already takes a timeout per app. Idle time counts from the last input or the app's unlock, whichever is later. The poll runs only while something is unlocked.

**Per-app relock rules (0.2)**

- F-09.4 Relock on switch-away: `immediately`, `afterGrace(seconds)` (10 s to 10 min), or `never`.
- F-09.5 Relock whenever the Mac locks: on/off (default on; Strict forces on).
- F-09.6 Re-authenticate after interval: `never` or 5 min to 24 h, counted from the last successful unlock, regardless of activity.
- F-09.7 Grace rule: switching back within the grace period does not need authentication. Grace never survives sleep, screen lock, Quick Lock or idle.

**Events:** `relockOnSleep`, `relockOnScreenLock`, `relockOnIdle`, `relockOnSwitch`, `relockOnInterval`, `graceStarted`, `graceExpired`.

## F-10 Recovery agent, launch at login, tamper resistance

**Decision D5:** this is tamper resistance and recovery, not tamper-proofing.

**Launch at login and restore (0.2)**

- F-10.1 CahVeil MUST start at login (`SMAppService`), load configuration, and run the startup scan (F-03.2).
- F-10.2 The user MUST be able to see and change this in Settings and in System Settings > General > Login Items. Turning it off is privileged and always asks: an authentication from the last 30 seconds does not count.
- F-10.2a On by default, and only for a copy in `/Applications` or `~/Applications`. CahVeil registers itself once per build (an update can lose the registration). If the item was switched off or removed in System Settings, CahVeil MUST NOT add itself back; it MUST show that in Settings and record `loginItemDisabled`.
- F-10.9 Log out, restart and shut down MUST NOT be blocked: CahVeil recognises the reason on macOS's quit event, hides the protected apps and quits without authentication. macOS quits ordinary apps first, so a cancel in an app's save dialog leaves CahVeil running untouched (seen on Ptah's Mac, 27 Dec 2026). If the session is still there 5 s after CahVeil quit (for example another menu-bar app refused), it MUST open again and lock everything. **Accepted risk (Ptah, 27 Dec 2026):** during those seconds protected apps can be opened unlocked, and a program running as the user could imitate that quit event. Every other quit stays privileged.

**Recovery agent (0.3)**

- F-10.3 The app MUST register a LaunchAgent (`SMAppService.agent(plistName: "com.cahveil.app.agent.plist")`) with `RunAtLoad = true` and `KeepAlive = { SuccessfulExit = false }`.
- F-10.4 Authenticated quit exits with status 0 (not relaunched). Crash, `kill`, or force quit exits abnormally and launchd relaunches the app.
- F-10.5 On launch, a leftover **running marker** means the last run ended abnormally: record `uncleanShutdownDetected`, then startup-scan and lock.
- F-10.6 The app MUST check `SMAppService.status` at launch and every 10 minutes. `requiresApproval` or `notRegistered` records `agentDisabled` and shows a degraded banner with a button to System Settings.
- F-10.7 Throttle: if the app is relaunched more than 5 times in 2 minutes, it MUST start in safe mode (curtain disabled, apps hidden, banner shown) to avoid a crash loop that blocks the Mac.
- F-10.8 **Uninstall** (privileged): unregister agent and login item, optionally erase configuration, events and evidence, quit with status 0, and show where the app bundle is so the user can move it to the Trash.

**Limitations to document in-app:** an administrator or anyone who can run commands as the user can unload the agent, revoke the background item, edit files or delete the app. CahVeil records what it can see and recovers what it can; it cannot prevent this.

**Events:** `loginItemEnabled`, `loginItemDisabled`, `quitForSessionEnd`, `appStarted`, `appQuitAuthorised`, `uncleanShutdownDetected`, `agentRegistered`, `agentDisabled`, `safeModeEntered`, `uninstalled`.

## F-11 Security activity log

- F-11.1 0.2: `SecurityEventStore` appends every event the engine emits. Writes are asynchronous and MUST NOT block the lock path.
- F-11.2 Events contain: time, type, app bundle ID and display name (if any), outcome, short structured details. They MUST NOT contain window titles, message content, file names, typed text or images.
- F-11.3 Retention: default 90 days and at most 10 000 events; oldest are purged first. Configurable 7 to 365 days.
- F-11.4 "Erase activity log" is privileged and itself records one `logErased` event as the first row of the new log.
- F-11.5 0.3: History screen with filters (app, type, date), counts per day, and export to CSV (privileged).

## F-12 Intruder snapshot

**Decision D3:** opt-in, threshold 3, retention 7 days.

- F-12.1 Off by default. Enabling it shows a setup sheet that explains what is captured, when, where it is stored, and that the camera light will turn on. It then requests camera permission.
- F-12.2 Trigger: the N-th consecutive failed authentication for the same app in the same lock (default N = 3, range 2 to 10). `authFailed` counts; `authCancelled` does not but is logged. A success resets the counter.
- F-12.3 Note for users: one `authFailed` from LocalAuthentication may already include several Touch ID tries, because the system dialog retries internally.
- F-12.4 Capture exactly one still frame (`AVCaptureSession` + `AVCapturePhotoOutput`), at most one capture per app per lock, and at most 10 per hour overall.
- F-12.5 Store JPEG encrypted with AES-GCM; the 256-bit key lives in the Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`). The record has time, app, failure count and capture status.
- F-12.6 If the camera is missing, busy or denied, record `snapshotSkipped(reason)` and continue locking normally. Authentication MUST never wait for the camera.
- F-12.7 History screen (privileged) shows thumbnails decrypted in memory only. Delete one, delete all.
- F-12.8 Retention purge runs at launch and every 6 hours; default 7 days, range 1 to 30.
- F-12.9 No cloud upload, no continuous recording, no audio.

**Events:** `snapshotCaptured`, `snapshotSkipped`, `snapshotDeleted`, `snapshotsPurged`.

## F-13 Quick Lock shortcut

- F-13.1 A global shortcut (default ⌃⌥⌘L, configurable, registered with Carbon `RegisterEventHotKey`) and a menu item MUST lock every protected app at once, clear exceptions and grace.
- F-13.2 Options: also hide all protected apps (default on); bring a neutral window forward (Finder or a chosen app); also start the screen saver.
- F-13.3 Quick Lock MUST work while the settings window is open, while paused (it ends the pause) and while degraded.
- F-13.4 Quick Lock is not privileged (locking never needs proof of identity).

**Events:** `quickLockActivated`.

## F-14 Notification masking feasibility

macOS gives third-party apps no public API to rewrite or suppress other apps' notifications. 0.5 starts with research and honest guidance.

- F-14.1 Spike: test on supported macOS versions whether banners and Notification Center entries from protected apps can be covered or avoided by (a) the curtain, (b) Focus filters, (c) per-app "Show previews: When unlocked / Never" settings, (d) auto-hiding the app.
- F-14.2 Deliver a "Notification privacy" panel that detects what it can, explains each protected app's preview setting, and deep-links to System Settings > Notifications.
- F-14.3 The product MUST NOT claim notification masking for any case the spike did not verify. Unverified cases are listed in the panel.
- F-14.4 Optional: close-on-quit (F-18) or auto-close of inactive protected apps as the strong option for users who need it.

## F-15 Face recognition research prototype

**Decision D4:** experimental, off by default, never a trusted method.

- F-15.1 Behind a feature flag in Settings > Labs, off by default; Strict preset disables it.
- F-15.2 Pipeline: `AVCaptureSession` → Vision face detection and landmarks → on-device Core ML face-embedding model → cosine similarity against enrolled embeddings.
- F-15.3 Enrolment captures several poses; only embeddings are stored, encrypted; never raw images.
- F-15.4 Face MAY unlock apps whose override allows it, as a convenience. It MUST NOT authorise privileged actions and MUST NOT be labelled a second factor.
- F-15.5 Liveness is a research question. A blink check alone is not liveness (a replayed video blinks). The prototype MUST be tested against printed photos, phone screens and video replay.
- F-15.6 Exit criteria to leave "Labs": false-accept rate ≤ 1 in 10 000 on the test set, false-reject ≤ 5 %, spoofing suite passed. Otherwise it stays experimental.
- F-15.7 Presence-based ideas (lock when the owner's face leaves the camera, blur when a second face appears) MAY be explored in the same prototype because they only ever lock, never unlock.

## F-16 Temporary exceptions

- F-16.1 A user MAY exempt an app, or (with F-17) one window, for a chosen time up to the profile's maximum (Home 60 min, Office 15 min, Strict not allowed).
- F-16.2 Granting an exception is privileged. Exceptions show a countdown in the menu bar.
- F-16.3 Exceptions end at expiry, Quick Lock, sleep, screen lock, or app exit, whichever is first. They are persisted with their expiry so a relaunch does not extend them.

**Events:** `exceptionGranted`, `exceptionExpired`, `exceptionRevoked`.

## F-17 Per-window shields and exclusions

- F-17.1 With Accessibility permission, `WindowTracker` observes protected apps' windows (`AXObserver`: created, moved, resized, minimised, destroyed) and identifies them by AX identifier, title hash and role.
- F-17.2 Inactive protected apps that are locked but visible (for example on another display) MAY show window shields that track their windows in real time.
- F-17.3 Users MAY exclude specific windows (stored as `excludedWindowIdentifiers`). An excluded window is never shielded; the app's other windows are.
- F-17.4 Activation of a locked app still uses the F-01 curtain. Window shields never replace hide-on-lock.
- F-17.5 Without Accessibility permission, fall back to F-01 only and say so.

## F-18 Close-on-quit protection

- F-18.1 The quit confirmation MAY offer "Close protected apps" in addition to "Hide protected apps", controlled by a setting (default: hide).
- F-18.2 Closing first sends a normal quit (`terminate()`), so apps can ask to save. Apps that do not quit within 10 s are listed; CahVeil MUST NOT force-terminate unless the user confirms per app.
- F-18.3 An optional "Close inactive protected apps after N minutes" setting (MakLock's auto-close) MAY reuse the same path, off by default, with a warning about unsaved work.

**Events:** `appsHiddenOnQuit`, `appsClosedOnQuit`, `appCloseRefused`.

## F-19 Updates and What's New

**Part A: find and announce (0.2)**

- F-19.1 With **Automatic updates** on (default), CahVeil MUST ask GitHub for the latest published release about 10 s after launch and then once a day. Drafts, pre-releases and unreadable version tags are never offered. A failed automatic check says nothing and is tried again an hour later.
- F-19.2 A newer release shows as a dot on the menu bar shield and one row in the panel. No alert, no notification, and nothing restarts by itself.
- F-19.3 With Automatic updates off, CahVeil MUST NOT contact GitHub and MUST show no dot. "Check Now" in Settings still works. The switch needs no authentication, because it changes no lock.
- F-19.4 When the release cannot be installed in the app (it has no signature, this build has no update key, or this copy of CahVeil cannot replace itself), "Download" opens the release's DMG in the browser. The link MUST be an `https://github.com/ptahsohn/cahveil/releases/` address; anything else opens the releases page. The user quits CahVeil (authenticated, F-04.1) and opens the DMG, which installs itself.
- F-19.5 The first launch of a newer version shows the What's New window once: the new version, the previous one if known, and a link to the releases page. It MUST wait while a lock card is up, sit below the card and covers, and never show on a first install or a downgrade. If the keyboard guard's permission is missing it MUST say so, because macOS drops it when an ad-hoc signed app changes.
- F-19.6 The artwork is computed from the version number (`RidgeField`), so each release has its own and none has to be drawn. With Reduce Motion on it appears finished. The window and the artwork follow the Mac's light or dark mode.

**Part B: install in the app (0.2)**

- F-19.7 CahVeil downloads the update itself, verifies it against a CahVeil signing key built into the app, and installs it on Restart. A download that does not match MUST be deleted and never opened.
  - With Automatic updates on, a found release downloads quietly and the row says Restart. With them off, it downloads only after Check Now and Download.
  - The signature is Ed25519 over the whole DMG, in `CahVeil-<version>.dmg.sig` next to it. It is checked after the download and again on Restart.
  - The app inside MUST have CahVeil's bundle identifier and exactly the version offered, so an old signed DMG cannot be passed off as a new one, and MUST be able to open on this macOS.
  - The installed copy MUST NOT carry the quarantine flag. A copy that macOS runs from a temporary place (App Translocation) cannot replace itself and offers the browser download instead (F-19.4).
  - The selected apps are hidden before the swap, as on Quit. If any step before the swap fails, the running CahVeil keeps running.
- F-19.8 Restart MUST need Touch ID or the password every time. An authentication from the last 30 seconds (F-04.2) does not count. Otherwise "update" would be a way to switch protection off.

**Privacy:** the check is one unauthenticated request to `api.github.com` with no identifier, cookie or version in it. The download comes from `github.com` in the same way. GitHub sees the Mac's IP address.
