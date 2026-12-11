# CahVaultLock

A native macOS application-locking utility, being rebuilt with an adaptive, per-application privacy shield. This repository is a clean first implementation scaffold informed by the uploaded MakLock source archive.

## Design documents

- [ARCHITECTURE.md](ARCHITECTURE.md): revised architecture with the Security Policy Engine
- [docs/ROADMAP.md](docs/ROADMAP.md): combined roadmap and settled decisions
- [docs/FEATURE-SPECS.md](docs/FEATURE-SPECS.md): feature specifications F-01 to F-18
- [docs/DATA-MODELS.md](docs/DATA-MODELS.md): data models, storage and migration
- [docs/SECURITY-STATES.md](docs/SECURITY-STATES.md): security-state diagrams
- [docs/TEST-PLAN.md](docs/TEST-PLAN.md): test plan and release gates
- [REVIEW.md](REVIEW.md): code review of 0.1.0

## Current implementation status

Version 0.1.0, milestone 0.1 ("stabilise") in progress. Implemented so far:

- **Security Policy Engine** (`Sources/CahVaultLock/Policy`): a pure, deterministic state machine that makes every lock decision. 35 unit tests, including a randomized invariant run over 2 000 event sequences.
- **Lock curtain and input blocking:** a locked app is hidden and every display is covered while CahVaultLock holds keyboard focus. Typing, Cmd+N and the app's menus cannot reach it.
- **Fail closed:** locking no longer depends on finding a window.
- **Lifecycle:** launch, activation, startup scan of running apps, termination, and "quit but still running" (Messages, Mail).
- **Authenticated quit, pause (15 min / 1 h / until login) and delist**, one persisted protection flag, and a 5-minute unlocked settings session.
- **Safety net:** emergency key ⌃⌥⇧⌘U removes the lock screen without unlocking; Finder, System Settings, Terminal, Activity Monitor and others can never be locked; the lock card collapses after 60 s.
- Security events go to the unified log (subsystem `com.cahvaultlock.app`) until the persistent activity log arrives in 0.2.

Still to verify before the 0.1 gate: the manual bypass suite B-01 to B-15 in [docs/TEST-PLAN.md](docs/TEST-PLAN.md#5-adversarial-bypass-suite) on one and two displays.

Developer aid: Debug builds append every engine event and command to the file named by the `CVL_TRACE_FILE` environment variable.

## Important limitations

1. CahVaultLock is a privacy layer running as your user, not OS-enforced access control. Anyone who can run commands as you, an administrator, or someone with your Mac password can get past it.
2. Notification banners from protected apps still show their content (see F-14 in the specs).
3. Nothing re-locks on idle, sleep or screen lock yet, and there is no launch at login or recovery after a kill. These are milestones 0.2 and 0.3.
4. Authentication uses macOS `deviceOwnerAuthentication`: Touch ID with the Mac login password as fallback. A separate CahVaultLock password is planned for 0.4.
5. Builds are ad-hoc signed, not notarized.

## Build

Requires macOS 13+, Xcode 15+, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
cd CahVaultLock
xcodegen generate
open CahVaultLock.xcodeproj
```

Select the CahVaultLock scheme and build. For development, run locally from Xcode. Do not distribute until signing, notarization, permission prompts, recovery and bypass-resistance testing are complete.

## Adaptive privacy modes

The mode sets how the lock screen looks while an app is locked: **Minimal** dims the screen, **Balanced** blurs it, **Maximum** covers it completely. Per-window shields that follow individual windows are planned for 0.5.

## Design and source reference

The uploaded MakLock archive is MIT-licensed. CahVaultLock is a clean-room project scaffold informed by its architectural ideas, not a copy of its existing full-screen overlay implementation. The original MIT license is retained in `THIRD_PARTY_MAKLOCK_LICENSE.txt`; preserve the original copyright and license notice if redistributing any copied MakLock code. No upstream source files are copied into this scaffold.

## Build configuration note

The included `project.yml` is an XcodeGen project specification. Run `xcodegen generate` to produce `CahVaultLock.xcodeproj`. The generated project is intentionally not committed in this starter archive.

## Menu-bar and quit behaviour

CahVaultLock runs as a menu-bar utility without a Dock icon. Its menu shows the protection status and offers Settings, Pause (15 minutes, 1 hour, until next login) or Resume, and Quit. Quitting asks whether to keep all selected apps hidden and then requires Touch ID or your password. If any selected app cannot be hidden, CahVaultLock stays running and reports it. Pausing, resuming and delisting an app also require authentication; adding an app does not.

macOS hiding is not an access-control boundary after CahVaultLock exits. The recovery agent planned for 0.3 relaunches it after an unexpected exit.

## App icon and DMG packaging

The generated shield-and-fingerprint icon is included in `Resources/Assets.xcassets/AppIcon.appiconset`. See [`BUILD-DMG-GUIDE.md`](BUILD-DMG-GUIDE.md) for the Mac/Xcode steps. Run `./scripts/build-dmg.sh` on macOS to create an unsigned development DMG for local testing; public distribution requires Developer ID signing and notarization.
