# CahVaultLock review and roadmap

_11 December 2026_

## Summary

CahVaultLock (renamed from VaultLock) is a clean, readable ~520-line scaffold with one idea that beats MakLock: a per-window shield with adaptive privacy modes instead of a full-screen blur. Today, though, it is a privacy curtain rather than a lock. The biggest gaps are that the protected app keeps keyboard focus behind the shield, protection fails open when no window is found, and nothing re-locks on idle, sleep or screen lock. MakLock is about 8x larger and covers much more of the lifecycle. Every gap below can be fixed with public APIs.

The rename and a Release DMG are done: `dist/CahVaultLock-0.1.0.dmg`, bundle id `com.cahvaultlock.app`, original icons kept. It builds and launches on macOS 27.2 with Xcode 27.2.

## Feature comparison with MakLock

| Area | MakLock 1.0 | CahVaultLock 0.1 |
|---|---|---|
| Trigger on launch | Yes (didLaunch) | No, activation only |
| Trigger on switch | Yes | Yes |
| Apps already running at startup | Scanned and locked | Ignored until next activation |
| Overlay | Full-screen blur, all displays, screenSaver level | Per-window shield, floating level, one window |
| Input blocking | Covers everything | Keyboard still reaches the app |
| Auth | Touch ID, Apple Watch proximity, own password (Keychain) | Touch ID or Mac password via LocalAuthentication |
| Re-lock on Cmd+Q for background apps | Yes (no-windows check) | Only on real termination |
| Idle / sleep / screen lock | Yes | No |
| Auto-close inactive apps | Yes | No |
| Panic key, system blacklist, overlay failsafe | Yes | Written as a principle, not implemented |
| Onboarding, launch at login, updates | Yes | No |
| Adaptive privacy modes, per-window exclusions | No (per-window is on their roadmap) | Yes, model only |

## Security gaps and bugs found

1. **Keyboard bypass (critical).** The shield and card are non-activating panels, so the protected app stays frontmost and keeps keyboard focus. Typing, Cmd+F, Cmd+N, the menu bar and shortcuts all work behind the blur, and a new window from Cmd+N appears unshielded. Fix: while locked, cover all displays (as MakLock does) or have CahVaultLock take and hold key focus, and re-cover the app on every activation attempt.
2. **Fails open when no window is found.** `showShield` returns nil when CGWindowList finds no large layer-0 window, which is common just after launch, in fullscreen Spaces and with minimized windows. Then neither the shield nor the auth card appears. Fix: treat "cannot shield" as a full-screen lock, never as unlocked.
3. **The shield does not follow the window.** The frame is captured once, so moving, resizing, switching Spaces or going fullscreen exposes content. Only the largest window is covered; other windows, sheets and popovers are not. Fix: an AXObserver per app (moved, resized, window-created notifications) with one shield per window. The planned exclusions list needs this anyway.
4. **Content flashes before the shield.** Activation notifications arrive after the app has drawn. Fix: hide the app at once on lock (`NSRunningApplication.hide()`) and unhide only after auth, or pre-cover the screen.
5. **Mission Control, App Exposé, Dock previews and the window switcher** still show live thumbnails. Hiding locked apps handles most of this.
6. **Notifications leak content.** Banners from Messages, Mail and others show text whatever the lock state. Options: auto-close (MakLock's approach) or guide the user to set previews to "When Unlocked" per app.
7. **Two separate "protection enabled" flags.** The menu toggles `ProtectionCoordinator.isProtectionEnabled`, Settings toggles `ProtectionStore.isProtectionEnabled`. They disagree and neither is saved. Merge them into one saved setting.
8. **Anyone at the Mac can switch it off.** Pause, Delist and Quit need no authentication, so the lock is only as strong as one menu click. Gate them behind the same auth (MakLock has SettingsAuthService for this).
9. **Unlocks last too long.** With relockOnSwitch off an app stays unlocked forever. Nothing clears state on sleep, screen lock (`com.apple.screenIsLocked`), fast user switching or idle. Add one lock-policy engine with timeouts.
10. **Background-app quit.** Messages, Mail and others survive Cmd+Q. Add MakLock's "deactivated with no windows" check.
11. **Matching by bundle id only.** Fine for most apps, but consider also checking the code-signing team id and warning when a protected app runs from an unexpected path.
12. **Screen capture.** Set `sharingType = .none` on the auth card and shields so they stay out of screenshots and screen shares.
13. **No failsafe.** No panic hotkey, no blacklist for Terminal, Activity Monitor and System Settings, no overlay timeout. These matter more once input is really blocked (item 1).
14. **Build break on macOS 13.** Settings used `ContentUnavailableView`, which needs macOS 14 while the target is 13. Fixed in this pass with a plain view.

## Permissions the app will need

- **Accessibility:** required for per-window tracking and exclusions. The usage string is there but the app never asks; add an onboarding step with `AXIsProcessTrustedWithOptions`.
- **Screen Recording:** only if you want window titles or thumbnails on recent macOS. Avoid if you can.
- **Camera / Microphone:** only for the biometric ideas below. Each needs a usage string and shows the system indicator.
- **Bluetooth:** for Apple Watch or phone proximity.
- **Launch at login:** `SMAppService.mainApp`, no prompt.

These permissions are tied to the code signature. With ad-hoc signing each rebuild can look like a new app, so you may need to re-grant Accessibility after rebuilding.

## ML biometrics: face and voice, honestly

Touch ID matches inside the Secure Enclave against hardware-protected templates with strong anti-spoofing. Anything built on the webcam or microphone runs in your app's process, keeps its templates where a same-user process could read them, and can be spoofed. So face and voice should **not** replace Touch ID as the unlock factor. They can still make the app feel futuristic in ways that add security instead of removing it.

**Face (Vision + Core ML)**

- Vision detects faces and landmarks but does not say who someone is. Identity needs a face-embedding Core ML model (ArcFace/FaceNet style, converted with coremltools) plus your own enrollment and threshold tuning.
- The built-in FaceTime camera has no depth sensor, so a photo or video on a phone can fool it unless you add liveness checks (blink, head-turn challenge). Even then it is weaker than Touch ID.
- **Best uses:** (a) *Presence lock:* re-lock protected apps when your face has left the camera for N seconds. (b) *Shoulder-surfer alert:* blur protected apps when a second face appears behind you. (c) Optional *second factor:* Touch ID plus face match for high-risk apps. All on-device, no images stored, only embeddings in the Keychain.

**Voice**

- Apple has no public speaker-verification API. The Speech framework can check a spoken passphrase, but proving *who* is speaking needs a custom speaker-embedding model.
- Voice is easy to replay from a recording and struggles in noisy rooms. Treat it as convenience, for example a hands-free "Lock everything" command, which is safe because locking never needs proof of identity.

**Recommendation:** make Touch ID plus an own password (Keychain, salted PBKDF2 or Argon2 verifier) the real factors, then add face presence lock and shoulder-surfer detection as the headline ML features. That gives the capstone its futuristic angle and holds up in a security review.

## Proposed roadmap

> Superseded by the combined plan in [docs/ROADMAP.md](docs/ROADMAP.md), which merges this list with Ptah's backlog.

1. **Make the lock real:** hold focus or fall back to full-screen, hide on lock, fail closed, require auth for pause/quit/delist, one saved protection flag.
2. **Lifecycle parity with MakLock:** launch trigger, startup scan, sleep, screen lock, idle timeout, background-app quit, panic key, system blacklist.
3. **Per-window shields via Accessibility:** AXObserver tracking, multiple windows, exclusions picker. This is the differentiator.
4. **Own password and recovery:** Keychain verifier, recovery flow.
5. **ML layer:** face presence lock, shoulder-surfer blur, optional face second factor, voice "lock now".
6. **Distribution:** onboarding, launch at login, then Developer ID signing and notarization once you have a paid Apple Developer account.

None of these feature changes are started yet.

## What changed in this pass

- Copied the project into `/Volumes/Storage/Dev/Projects/CahVaultLock`. The original `VaultLock` folder is untouched.
- Renamed the target, scheme, sources, tests, entitlements, display name and strings to CahVaultLock. Bundle id `com.cahvaultlock.app` (tests `com.cahvaultlock.app.tests`), version 0.1.0 build 1. Icons unchanged.
- Fixed the macOS 13 build break (item 14).
- `scripts/build-dmg.sh` now uses Xcode even when `xcode-select` points at the Command Line Tools, ad-hoc signs the app, verifies the signature and the DMG, and writes `dist/CahVaultLock-<version>.dmg` with the app beside an Applications shortcut.
- Updated BUILD-DMG-GUIDE.md with current Gatekeeper steps.
