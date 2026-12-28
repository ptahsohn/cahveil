# CahVeil combined roadmap

Status: planning document · Project version stays **0.1.0** until the 0.1 milestone passes its release gate.

This roadmap merges three sources into one plan:

- Ptah's personal backlog (relock on sleep/wake/idle, Quick Lock, per-app relock policies, launch at login and recovery, activity log, temporary exceptions, close-on-quit, security profiles).
- Ptah's assessment of the five proposals (tamper resistance, intruder snapshot, per-app policies, face unlock, notification masking).
- The findings in [`REVIEW.md`](../REVIEW.md) (input passthrough, Cmd+N bypass, fail-open when no window is found, unauthenticated quit/pause/delist, missing lifecycle triggers).

## Settled decisions

| # | Decision | Where it is specified |
|---|---|---|
| D1 | One **global security profile** with optional **per-app overrides**. Presets **Home**, **Office** and **Strict Privacy** seed the global profile. | [FEATURE-SPECS F-07](FEATURE-SPECS.md#f-07-security-profiles-and-per-app-overrides), [DATA-MODELS §2](DATA-MODELS.md#2-policy-model) |
| D2 | The **Security Policy Engine** is the only component that decides when an app locks, when authentication is required and when an exception expires. Every other service executes its commands. | [ARCHITECTURE §3](../ARCHITECTURE.md#3-security-policy-engine) |
| D3 | Intruder snapshot after **3 consecutive failed attempts** (configurable 2 to 10), **7-day retention** (configurable 1 to 30 days), opt-in. | [F-12](FEATURE-SPECS.md#f-12-intruder-snapshot) |
| D4 | Face unlock is **experimental and off by default**. Touch ID and passwords stay the trusted methods. Face is never a claimed second factor. | [F-15](FEATURE-SPECS.md#f-15-face-recognition-research-prototype) |
| D5 | Tamper handling is described as **tamper resistance and recovery**, never tamper-proofing. There is always a transparent, authenticated way to disable or uninstall. | [F-10](FEATURE-SPECS.md#f-10-recovery-agent-launch-at-login-tamper-resistance) |
| D6 | The 0.1 milestone explicitly includes the review's **blockers**. A policy engine on top of a shield that does not block input protects nothing. | 0.1 below |
| D7 | The **Security Events store** (activity log data model and write path) lands in 0.2, before the features that write into it. Its history screen follows in 0.3. | [F-11](FEATURE-SPECS.md#f-11-security-activity-log) |
| D8 | Network names are a convenience condition, never proof of safety. Detection failure means "protect". | [F-08](FEATURE-SPECS.md#f-08-schedules-and-network-conditions) |

D7 is a small change to Ptah's order (the log moved from 0.4 to 0.2). Reason: the log is cheap, and the recovery agent, intruder snapshots, Quick Lock and the policy engine all write events. Designing its data model once avoids retrofitting.

## Priority map

| Priority | Feature | Spec | Milestone |
|---|---|---|---|
| P0 | Stabilise the foundation (blockers) | F-01 to F-05 | 0.1 |
| P1 | Security Policy Engine | F-06 | 0.1 (skeleton) → 0.2 |
| P1 | Profiles, presets, per-app overrides | F-07 | 0.2 |
| P1 | Relock on sleep, wake, screen lock and idle | F-09 | 0.2 |
| P1 | Per-app relock policies | F-09 | 0.2 |
| P1 | Quick Lock shortcut | F-13 | 0.3 |
| P1 | Tamper resistance and recovery agent | F-10 | 0.3 |
| P1 | Schedules | F-08 | 0.3 |
| P1 | False "hide failed" entries and stuck "degraded" status | F-01, F-11 | 0.2 (done) |
| P1 | Second protected app cannot be opened while another is unlocked | F-01, F-06 | Next release after 0.2.0 |
| P2 | Launch at login | F-10 | 0.2 |
| P2 | Updates and What's New | F-19 | 0.2 |
| P2 | Security activity log | F-11 | 0.2 (store) / 0.3 (screen) |
| P2 | Intruder snapshot | F-12 | 0.4 |
| P2 | CahVeil password and recovery | F-04 | 0.4 |
| P2 | Notification masking feasibility | F-14 | 0.5 |
| P3 | Temporary exceptions | F-16 | 0.5 |
| P3 | Per-window shields and exclusions (Accessibility) | F-17 | 0.5 |
| P3 | Trusted-network rules | F-08 | 0.5 |
| P3 | Close-on-quit protection | F-18 | 0.5 |
| P3 | Face recognition research prototype | F-15 | 0.6 |

## Milestones

Each milestone ends with the release gate in [TEST-PLAN §7](TEST-PLAN.md#7-release-gates). The version number moves only when that gate passes.

### 0.1 · Stabilise the foundation (blockers first)

Goal: when CahVeil says an app is locked, nobody at the keyboard can read or type into it without authenticating.

- **F-01 Lock curtain and input blocking.** On lock, hide the protected app and cover all displays with a curtain owned by CahVeil, which takes key focus. Fixes typing passthrough and the Cmd+N new-window bypass.
- **F-02 Fail closed.** If no window can be found or measured, the app is still locked (curtain plus hide). Never skip the lock.
- **F-03 Complete lifecycle triggers.** Launch, activation, startup scan of already-running protected apps, termination, and the "quit but process stays alive" case (Messages, Mail).
- **F-04 Privileged actions need authentication.** Quit, pause, delist and security settings changes. Merge the two "protection enabled" flags into one persisted value.
- **F-05 Safety net.** Emergency recovery key that collapses the curtain **without unlocking** (apps stay hidden and locked), a non-lockable system list, card timeout fallback, `sharingType = .none` on curtain and card.
- **F-06 Policy Engine skeleton.** Move every lock decision out of `ProtectionCoordinator` into a pure, testable engine with the per-app lock state machine. No new user-facing policy yet.
- Test harness: fakes for workspace events, clock, authenticator, shield presenter and app controller ([TEST-PLAN §3](TEST-PLAN.md#3-test-architecture)).

### 0.2 · Dependable policy core

Goal: CahVeil keeps protecting when nobody is watching it.

- **F-07** Global profile, Home / Office / Strict presets, per-app overrides.
- **F-09** Relock on sleep, wake, screen lock, screen saver, fast user switching and idle timeout. Per-app relock rules: immediately on switch, after a grace period, whenever the Mac locks, and re-authenticate after an interval.
- **F-10 (part)** Launch at login through `SMAppService`, restore the protected-app list and re-lock everything that is running at startup.
- **F-11 (store)** Security Events store: data model, write path, bounded retention, erase-all. No message content ever.
- **F-19** Updates: part A finds and announces a release and shows What's New; part B installs it in the app.
- **F-01, F-11 (fix)** False "hide failed" entries and a stuck "degraded" status. *(Backlog, requested 2026-12-27. **Done:** merged 2026-12-28 in PR 19. B-35 was run the same day on the 0.2.0 test build: Ptah reported it as expected, and the log showed no `hideFailed` in 14 Card only openings and every `degradedEntered` cleared.)*
  - **Found:** the once-a-second check can run before macOS has finished hiding an app, so it covers the screen and logs `degradedEntered` (`hideFailed`) for a hide still in progress. The six `hideFailed` entries seen came 37 to 272 ms after `lockShown`. One `backgroundHideFailed` came 7 ms after a relock on switch and cleared 1.9 s later. That fits the cover's normal removal, which needs two once-a-second checks with the app off screen, so step 1 below should prevent it. By the code the cover was up during that time, but the history cannot confirm it. If the card closes within about 3 s, `degradedCleared` is never logged. Separately, nothing resets the engine's `shieldUnavailable`, so the menu shows "degraded" until CahVeil restarts.
  - **Fix:**
    1. `checkCover` and `checkBackgroundExposure` wait until 0.5 s after CahVeil first asked for that hide. Repeated hide requests do not restart the wait. The 0.5 s check in `verifyHidden` stays, so an app macOS really refuses to hide is still covered.
    2. Log `degradedCleared` whenever a fallback cover ends, with the reason: hidden, unlocked, dismissed or quit.
    3. Clear the degraded status once a lock card is drawn successfully.
    4. Add tests for all three.
  - **Does not fix:** with Card only, an app's content can stay visible for up to about 0.5 s while macOS hides it. Today an early check sometimes covers it sooner by luck. Blackout covers every display at once.
- **F-01, F-06 (fix), next release after 0.2.0** A second protected app cannot be opened while another is unlocked with "Relock when switching away" off. *(Backlog, found in Ptah's QA of the 0.2.0 test build, 2026-12-28. Not started.)*
  - **Found:** with TextEdit unlocked in full screen on an AirPlay display, clicking WhatsApp in the Dock never showed its lock card. The log has about 28 pairs of `lockShown` and `lockAbandoned` (`otherAppSelected`), 9 to 36 ms apart, between 12:01:34 and 12:02:26 local time. It fails safe: WhatsApp stays locked. The same code is in 0.1.2, so it is not new in 0.2.
  - **Likely cause** (read from the code, not reproduced): hiding WhatsApp makes macOS bring TextEdit forward again, and the engine's `activated()` takes any activation of an unlocked app as the user choosing it, so it closes WhatsApp's card. `isEchoOfOwnHide` covers only locked apps.
  - **Suggested fix:** for a short settle time after a card is shown, an unlocked app coming forward does not close it, unless the user chose that app. The card's app stays hidden and locked either way.
  - **Tests:** a new engine test for the settle time, and `testActivatingUnlockedAppWhileAnotherIsCurtainedRecordsAbandon` changed to activate the unlocked app after it (today it expects the abandon at the same instant). By hand: repeat the case above on one display and on two.
- Settings storage moves from UserDefaults to a versioned file with migration from 0.1 data ([DATA-MODELS §6](DATA-MODELS.md#6-persistence-and-migration)).

### 0.3 · Control and recovery

- **F-13** Quick Lock shortcut: lock every protected app at once, optionally hide them and bring a neutral window forward.
- **F-10** Recovery agent: LaunchAgent that relaunches CahVeil after an unexpected exit, unclean-shutdown detection, agent-status monitoring, transparent authenticated uninstall.
- **F-08** Schedules (weekly time windows per profile or app).
- **F-11 (screen)** Activity history screen with filters and erase.

### 0.4 · Evidence and stronger credentials

- **F-12** Intruder snapshot: opt-in, single still frame, encrypted local store, history screen, retention purge, delete-all.
- **F-04 (part)** Optional CahVeil password (salted PBKDF2 verifier in Keychain) for Macs without Touch ID or for users who do not want the Mac login password to unlock apps. Recovery flow.

### 0.5 · Advanced policy and research

- **F-16** Temporary exceptions with expiry, per app or per window.
- **F-17** Per-window shields with Accessibility tracking and window exclusions (the original VaultLock "option C" idea).
- **F-14** Notification masking feasibility study, then a supported subset with honest limits.
- **F-08 (part)** Trusted-network rules.
- **F-18** Optional close-on-quit with unsaved-work handling.

### 0.6 · Face recognition research prototype

- **F-15** Experimental, disabled by default, behind a feature flag. Measured false-accept and false-reject rates, liveness research, no stored images. Ships only if its exit criteria pass.

## Out of scope for this roadmap

- Protection against an administrator, root, a debugger, or malware running as the same user.
- Developer ID signing and notarization (needs a paid Apple Developer account; tracked separately).
- Voice unlock. Voice may return later only as a "lock now" convenience command, because locking never needs proof of identity.
- Cloud sync or upload of any data.
