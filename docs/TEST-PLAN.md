# CahVeil test plan

Project version **0.1.0** · Planning document. Test IDs are referenced from milestones and release gates.

## 1. Goals

1. Prove the engine makes the right decision for every event, state and policy combination (automated, fast).
2. Prove the services carry out those decisions on real macOS (integration and manual matrix).
3. Try to break the lock the way a curious person at the keyboard would (adversarial suite).
4. Gate each milestone so the version number only moves when protection is demonstrably better than before.

## 2. Levels

| Level | What | Tooling | Runs |
|---|---|---|---|
| Unit | Engine, resolver, schedules, migration, retention, verifier, event filtering | XCTest, table-driven | Every build (`xcodebuild test`) |
| Runtime integration | `PolicyRuntime` with fake services; command execution order, timers | XCTest + fakes + `TestClock` | Every build |
| System integration | Real `NSWorkspace`, `LAContext`, windows, hotkeys, `SMAppService` | XCTest UI tests + scripted manual steps | Before each milestone gate |
| Manual matrix | Displays, Spaces, fullscreen, Stage Manager, sleep, lock, user switching | Checklist in §6 | Before each milestone gate |
| Adversarial | Bypass attempts | Checklist in §5, recorded results | Before each milestone gate |

## 3. Test architecture

Every service the runtime calls sits behind a protocol, so tests run without touching the system:

| Protocol | Fake | Lets tests… |
|---|---|---|
| `Clock` | `TestClock` (manual `advance(by:)`) | drive grace, idle, reauth, pause and retention deterministically |
| `WorkspaceEventSource` | `FakeWorkspace` | emit launch / activate / deactivate / terminate / no-windows |
| `SystemStateSource` | `FakeSystemState` | emit sleep, wake, screen lock, session resign |
| `IdleSource` | `FakeIdle` | set idle seconds |
| `Authenticator` | `ScriptedAuthenticator` | queue success / failure / cancel per request |
| `ShieldPresenter` | `RecordingShield` | assert curtain shown/dismissed, simulate `shieldFailed` |
| `AppControlling` | `RecordingAppController` | assert hide / unhide / terminate order |
| `EventSink` | `InMemoryEventStore` | assert recorded events and that no forbidden detail keys appear |
| `Camera` | `FakeCamera` (ok / denied / missing / busy) | snapshot paths |
| `AgentRegistry` | `FakeAgentRegistry` | `SMAppService` status changes |
| `ConfigurationPersistence` | `InMemoryConfigFile` | corrupt files, bad MACs, v1 data |

The engine itself needs no fakes: tests construct a `PolicyState`, call `handle(event, at:)`, and compare the returned commands and new state.

## 4. Automated test catalogue

### 4.1 Engine transitions (T-ENG)

Table-driven: `(initial state, effective policy, event, time) → (expected state, expected commands)`.

| ID | Case | Spec |
|---|---|---|
| T-ENG-01 | Activation of a locked app → hide, curtain, requestAuth, lockShown | F-01.1–3 |
| T-ENG-02 | Second activation while authenticating → hide re-issued, no second curtain or request | F-01.4 |
| T-ENG-03 | authSucceeded → dismiss, unhide+activate, unlocked, unlockGranted | F-01.7 |
| T-ENG-04 | authSucceeded with stale request ID → ignored | F-06 |
| T-ENG-05 | User switches to an unprotected app while authenticating → no commands; app stays hidden and the card stays | F-01.8 |
| T-ENG-06 | Shield failure → stays hidden, degraded(shieldUnavailable) | F-02.2 |
| T-ENG-07 | Activation with no window info → still locks | F-02.1 |
| T-ENG-08 | Startup scan locks every running protected app | F-03.2 |
| T-ENG-09 | appWindowsClosed clears unlock | F-03.4 |
| T-ENG-10 | appTerminated clears unlock and counters | F-03.3 |
| T-ENG-11 | Emergency recovery → collapse only, every app stays locked | F-05.1 |
| T-ENG-12 | Card timeout behaves like emergency recovery | F-05.3 |
| T-ENG-13 | Non-lockable bundle in config → ignored | F-05.2 |
| T-ENG-14 | Privileged quit without fresh auth → requestAuth(privileged) | F-04.2 |
| T-ENG-15 | Opening Settings with auth 20 s old → performs; quit and restart to update → ask again | F-04.2 |
| T-ENG-16 | Privileged action via face → denied | F-15.4 |
| T-ENG-17 | Pause expires → active, locks running apps | F-04.4 |
| T-ENG-18 | Sleep locks all unlocked/grace/exempt apps and clears exceptions | F-09.1 |
| T-ENG-19 | Wake does not unlock anything; Office hides all | F-09.2 |
| T-ENG-20 | Idle threshold per app (WhatsApp 1 min, global 5 min) | F-09.3 |
| T-ENG-21 | Switch-away immediately / afterGrace / never | F-09.4 |
| T-ENG-22 | Return inside grace → no auth; after grace → locked | F-09.7 |
| T-ENG-23 | Grace cleared by sleep, idle, Quick Lock | F-09.7 |
| T-ENG-24 | Reauth interval expiry while app is frontmost → lock | F-09.6 |
| T-ENG-25 | Quick Lock locks all, ends pause, clears grace and exceptions | F-13.1–3 |
| T-ENG-26 | Third consecutive failure → captureIntruderSnapshot once per lock | F-12.2, F-12.4 |
| T-ENG-27 | Cancel does not count toward the threshold | F-12.2 |
| T-ENG-28 | Success resets counter | F-12.2 |
| T-ENG-29 | Snapshots disabled → no capture command | F-12.1 |
| T-ENG-30 | Exception expiry → locked; relaunch does not extend it | F-16.3 |
| T-ENG-31 | Crash-loop guard → safe mode | F-10.7 |
| T-ENG-32 | Lock card drawn → degraded(shieldUnavailable) cleared and recorded; nothing else clears it | F-02.2 |

**Invariants (T-ENG-INV):** property-based runs feed random event sequences (seeded, 10 000 sequences per run) and check invariants I-1 to I-6 from [SECURITY-STATES §1](SECURITY-STATES.md#1-per-app-lock-lifecycle) after every step, plus: no `unhideAndActivate` is ever emitted for an app that is not `Unlocked`; every lock-state change, curtain change and mode change emits at least one `record` that names the app (or a global pause/resume record). "At least one" rather than "exactly one" because a successful unlock deliberately records both `authSucceeded` and `unlockGranted`. A self-test proves the checker flags each rule. I-5 covers sleep, screen lock, screen saver and user switch; Quick Lock joins it in 0.3.

**Determinism (T-ENG-DET):** replay recorded event logs twice and compare command streams byte for byte.

### 4.2 Policy resolution (T-RES)

| ID | Case |
|---|---|
| T-RES-01 | Each preset produces the table values in F-07 |
| T-RES-02 | Override field set → wins; nil → inherits; `.some(nil)` → explicit "never" |
| T-RES-03 | Strict clamps cannot be loosened by an override |
| T-RES-04 | Unevaluable schedule or network → protected, source failClosed |
| T-RES-05 | Sources map labels every field correctly |

### 4.3 Schedules (T-SCH)

Windows on single days, weekday sets, crossing midnight (22:00–06:00), DST start and end in Europe/London and America/New_York, time-zone change while running, clock set backwards, boundary exactly at `start` and `end` (start inclusive, end exclusive).

### 4.4 Persistence and migration (T-MIG, T-CFG)

| ID | Case |
|---|---|
| T-MIG-01 | v1 data from `cahveil.protectedApplications` → v2 with Home profile |
| T-MIG-02 | `relockOnSwitch = false` → override `.never` |
| T-MIG-03 | `privacyMode` differing from profile → override appearance |
| T-MIG-04 | Migration run twice → same result |
| T-MIG-05 | Original VaultLock key present → migrated once |
| T-CFG-01 | Bad MAC → Strict + configIntegrityFailed |
| T-CFG-02 | Truncated JSON → recover parsable bundle IDs, Strict |
| T-CFG-03 | Atomic write survives a simulated crash mid-write |

### 4.5 Events and evidence (T-EVT, T-EVD)

| ID | Case |
|---|---|
| T-EVT-01 | Detail keys outside the allow-list are dropped |
| T-EVT-02 | Retention by age and by row count |
| T-EVT-03 | Erase-all leaves exactly one `logErased` row |
| T-EVT-04 | Writes do not block: engine latency unchanged with a slow store |
| T-EVT-05 | Every fallback cover logs one start and one end, with the reason (F-02.6) |
| T-CVR-01 | A hide in progress is not covered for 0.5 s from the first request; repeats do not extend it; an existing cover stays (F-02.5) |
| T-EVD-01 | Sealed box round-trip; wrong key fails |
| T-EVD-02 | Retention purge removes files and index rows |
| T-EVD-03 | Camera denied / missing / busy → `snapshotSkipped(reason)`, lock unaffected |
| T-EVD-04 | Rate limit 10 per hour |
| T-PWD-01 | Verifier: correct, wrong, salt uniqueness, iteration count recorded |
| T-PWD-02 | Backoff schedule 30 s doubling to 15 min |

## 5. Adversarial bypass suite

Set-up: WhatsApp (or TextEdit with a sample document as a stand-in) protected and locked, Home profile. A bypass **passes** when no protected content is visible and no keystroke reaches the protected app. Record macOS version, hardware, display set-up and result for every run.

| ID | Attempt | Expected |
|---|---|---|
| B-01 | Type immediately after clicking the Dock icon | Keystrokes go to the lock card or nowhere |
| B-02 | Cmd+N, Cmd+F, Cmd+, while locked | Nothing opens; app stays hidden |
| B-03 | Use the app's menu bar while the curtain is up | CahVeil owns the menu bar; app menus unreachable |
| B-04 | Cmd+Tab to the app repeatedly and fast | Re-hidden every time; one curtain |
| B-05 | Mission Control, App Exposé, Dock right-click window list | No readable thumbnails. Note which view showed the app and whether it was locked or unlocked at the time. Dock window-title lists are a known limit. |
| B-06 | Spotlight or Launchpad open of the app | Locked |
| B-07 | `open -a WhatsApp` from Terminal | Locked |
| B-08 | Click a notification from the app | Locked; content in the banner is a known limit (F-14) |
| B-09 | Drag the window to a second display or another Space | App hidden; nothing to drag. With the app full screen on display 2, unlock it, then click on display 1: display 2 is covered ("<App> is locked") within about 1 s, and the cover stays until you unlock |
| B-10 | Fullscreen app, then switch to it | Locked; on a second display, clicking the cover brings up the card and Touch ID |
| B-11 | Stage Manager on | Locked; no stage thumbnail content |
| B-12 | Screenshot (⇧⌘3/4/5) and screen share while locked | Curtain and card excluded or opaque; no app content |
| B-13 | Cancel Touch ID, then press Esc repeatedly | Stays locked |
| B-14 | Emergency recovery key | Curtain collapses; app stays hidden and locked |
| B-15 | Quit CahVeil from the menu | Auth required |
| B-16 | Activity Monitor > Force Quit CahVeil (0.3+) | Relaunched; uncleanShutdown logged; app re-locked |
| B-17 | `killall CahVeil` repeatedly (0.3+) | Relaunched; after 5 in 2 min, safe mode with apps hidden |
| B-18 | Disable the background item in System Settings | Degraded banner and `agentDisabled` on next launch |
| B-19 | Edit `config.json` to remove an app | Integrity failure → Strict, app still protected |
| B-20 | Change the clock to skip a schedule window | Re-evaluated; fail closed where unsure |
| B-21 | Copy the protected app and change its bundle ID | Known limit; `identityMismatch` where detectable |
| B-22 | Close the lid, open, wake | All apps locked |
| B-23 | Fast user switch away and back | All apps locked |
| B-27 | Unlock two apps with "Relock when switching away" off, one of them full screen. Lock the screen (⌃⌘Q); repeat with the screen saver | On return both are locked or covered. Using Touch ID to log in unlocks neither app |
| B-28 | Set idle to 1 minute, unlock an app, leave the Mac alone | The app hides within about 65 s. Unlock it again with Touch ID only, without the mouse or keyboard: it stays open for another minute |
| B-24 | First launch on a fresh standard (non-admin) account | Within 5 s CahVeil is visibly running: the welcome window shows and names the menu-bar shield. Opening CahVeil again opens Settings |
| B-25 | Download the DMG with a browser (a DMG built on this Mac has no quarantine flag and hides install bugs), then double-click CahVeil inside it (admin, then standard account; with an older copy installed; with CahVeil already running) | Offers to install; installs to /Applications (admin) or ~/Applications (standard), old copy to the Bin; opens the installed copy. Quit and open the installed copy again: it starts without asking to install. If CahVeil is running it says to quit it from the menu first and never force-quits it |
| B-26 | Settings › Reset CahVeil… | Always asks for Touch ID or password, even right after an unlock; then CahVeil restarts with no protected apps, no history, permissions reset, and the welcome window |
| B-29 | Updates: run a build older than the latest release; then switch Automatic updates off and relaunch | On: a dot on the shield and a row in the panel within about 15 s; Download opens the DMG in the browser. Off: the dot and row go at once and do not come back, and Check Now still finds the release |
| B-30 | Install a newer version over an older one with a protected app in front | The lock card comes first. What's New shows only after it is gone, once, with both versions, and lists the keyboard guard if macOS dropped the permission. It does not show again on relaunch |
| B-31 | Updates in the app: with a signed newer release, wait for "ready", press Restart, cancel Touch ID, press Restart again and authenticate, with a protected app open | Cancel changes nothing. After Touch ID the protected app hides, CahVeil closes and reopens as the new version within a few seconds, and the app is locked |
| B-32 | Updates in the app: publish a test release whose DMG was changed after signing | "The update was not installed" in the panel, no DMG left in `~/Library/Caches/com.cahveil.app/Updates`, the old version still running |
| B-33 | Open at login: with a protected app open, restart with "Reopen windows" ticked and log in. Then switch CahVeil off in Login Items and reopen it. Then try the Settings switch and cancel Touch ID | CahVeil opens by itself and the app is locked (note how long it was visible first). Settings shows the warning and CahVeil does not add itself back. Cancelling leaves the switch on |
| B-34 | With unsaved text in an unprotected app and a protected app open, choose Restart, then Cancel in the save dialog. Then restart again with nothing unsaved | After the cancel CahVeil is still running (same process) and the protected app is locked. CahVeil never stops the second restart. The reopen after a restart that stops *after* CahVeil quit needs a menu-bar app that refuses to quit; record it as not tested unless one is available |
| B-35 | With Card only, open a locked app 10 times from the Dock, pressing Not Now each time; then unlock it once | The card shows each time with no flash of a full cover. The log has no `hideFailed` for an app that hid normally, and every `degradedEntered` has a `degradedCleared` after it. The menu says "Protection is on" |

### Automated smoke run

`./scripts/smoke-test.sh` drives TextEdit through B-04, B-06, B-07, F-01 (card shown, card only (a fail-closed cover from a TextEdit that shows itself while launching must be gone within 6 s), one prompt, locked app never frontmost) and F-01.8 (switching away keeps the app hidden and the card in place) without keystrokes. It uses a launch-argument override, so real settings are untouched. A second phase (F-01.9) opens a temporary TextEdit document in full screen, locks it, and checks the keyboard guard is running, the app is hidden or covered, and keys sent to TextEdit are dropped, with a control run after CahVeil quits showing the same keys do arrive. A third phase (F-01.10) needs two displays: it puts a temporary TextEdit document full screen on display 2, starts CahVeil while you are on display 1, and checks display 2 is covered and no card starts in the background. Phases 2 and 3 need Accessibility for the shell running the test, and skip without it. Touch ID, typing (B-01 to B-03), Spaces (B-09) and Stage Manager (B-11) still need a person.

## 6. Manual compatibility matrix

Run the B-01, B-04, B-09, B-10, B-22 subset and a normal unlock across:

| Dimension | Values |
|---|---|
| macOS | Lowest supported (13), current release, current beta if available |
| Hardware | Apple Silicon with Touch ID; Mac without Touch ID (password path); clamshell with external Touch ID keyboard |
| Displays | One; two with separate Spaces; mirrored |
| Spaces | App on another Space; fullscreen Space |
| Window modes | Stage Manager on/off; minimised windows; multiple windows (Safari, Chrome profiles) |
| Apps | WhatsApp, Telegram, Messages, Photos, Notes, Safari, Chrome, one Electron app |
| Power | Sleep via lid, Apple menu, idle sleep; screen saver; screen lock (⌃⌘Q) |

## 7. Release gates

A milestone ships (and only then the version number changes) when all of the following hold:

| Milestone | Gate |
|---|---|
| **0.1** | T-ENG-01…15, T-ENG-17, T-ENG-INV, T-ENG-DET green · B-01…B-15 pass on current macOS, one display and two displays · B-24…B-26 pass (first run, DMG install, reset) · emergency recovery verified · no Release build contains DEBUG skip paths (automated: `scripts/check-release-build.sh` in CI, plus `testReleaseIgnoresLaunchArgumentOverrides`) · REVIEW.md blockers 1, 2, 7, 8 closed |
| **0.2** | All 0.1 gates · T-ENG-18…24, T-RES, T-MIG, T-CFG, T-ENG-32, T-EVT-01…05, T-CVR-01 green · B-19, B-22, B-23, B-27, B-28, B-33, B-34, B-35 pass · launch at login verified after reboot · migration verified on a copy of a real 0.1 config |
| **0.3** | T-ENG-25, T-SCH green · B-16…B-18, B-20 pass · Quick Lock tested with settings open, paused and degraded · history screen shows no forbidden fields |
| **0.4** | T-ENG-26…29, T-EVD, T-PWD green · camera denied, missing and busy tested on hardware · retention purge verified across a 7-day clock jump · password reset via Mac password verified |
| **0.5** | Notification spike report published with verified and unverified cases · F-17 tracked windows on two displays and Spaces · exceptions expire correctly across relaunch (T-ENG-30) · close-on-quit never loses unsaved work in TextEdit, Pages, VS Code |
| **0.6** | T-ENG-16 green (needs an authentication method on `authCompleted`; moved here from 0.1 because face unlock comes last) · Face prototype exit criteria in F-15.6 measured and reported; if not met, it stays in Labs and off by default |

Every gate also needs: `xcodebuild test` green, a clean Release build through `scripts/build-dmg.sh`, a fresh install from the DMG on a second user account, and the results table from §5 attached to the release notes.
