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

This is **Milestone 0 / architecture spike**, not a security-hardened release. It includes:

- SwiftUI menu-bar app shell and settings window.
- Protected-app model and local preferences storage.
- NSWorkspace activation/deactivation monitoring.
- Touch ID / macOS account-password authentication through `LocalAuthentication`.
- Adaptive privacy modes: Minimal, Balanced (material blur), Maximum (opaque cover).
- Option C protection policy: protect all app windows by default, with a persisted model field for per-window exclusions (the Accessibility window picker is a next milestone).
- A compact floating authentication card rather than a full-screen overlay.
- CoreGraphics-based target-window frame discovery.

## Important limitations to address before daily use

1. The current window geometry lookup chooses the largest on-screen normal window for the target process. Multi-window selection, Spaces, Stage Manager, fullscreen apps, minimized windows, and display coordinate edge cases need dedicated testing.
2. A shield panel positioned over a target window is a privacy layer, not a kernel-level security boundary. Accessibility and window-server behaviour can vary by app and macOS release. Do not rely on this build to protect high-risk material yet.
3. Authentication currently uses macOS `deviceOwnerAuthentication`: Touch ID where available, with the Mac login password fallback. A separate CahVaultLock master password with salted key derivation and Keychain-backed verifier is not implemented yet.
4. The starter does not yet implement a panic shortcut, recovery flow, secure auto-start, persistent audit log, notification suppression, or a signed/notarized installer.
5. The project has not been compiled in this environment because Xcode/macOS SDK is not available here. Generate/open it on a Mac and resolve compiler or SDK-specific issues before running.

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

- **Minimal:** card only (no window shield).
- **Balanced:** translucent material shield over the detected target window.
- **Maximum:** opaque shield over the detected target window.

The authentication card is a separate compact panel. The intended next step is to anchor it to the target window's geometry and improve window tracking through Accessibility APIs.

## Design and source reference

The uploaded MakLock archive is MIT-licensed. CahVaultLock is a clean-room project scaffold informed by its architectural ideas, not a copy of its existing full-screen overlay implementation. The original MIT license is retained in `THIRD_PARTY_MAKLOCK_LICENSE.txt`; preserve the original copyright and license notice if redistributing any copied MakLock code. No upstream source files are copied into this scaffold.

## Build configuration note

The included `project.yml` is an XcodeGen project specification. Run `xcodegen generate` to produce `CahVaultLock.xcodeproj`. The generated project is intentionally not committed in this starter archive.

## Menu-bar and quit behaviour

CahVaultLock runs as a menu-bar utility without a Dock icon. Its menu provides Settings, Pause/Resume Protection, and Quit. Quitting displays a confirmation asking whether to keep all selected apps hidden. Choosing **Yes, Keep Hidden & Quit** hides all currently running apps that remain selected for protection, then quits CahVaultLock. Choosing **No, Stay Open** cancels the quit. If any selected app cannot be hidden, CahVaultLock remains running and reports the failure. Users who want to use an app normally without CahVaultLock must **Delist** it in Settings first.

Note: macOS hiding is not a persistent access-control boundary. A hidden app may be reactivated after CahVaultLock quits. The confirmation is intended to avoid leaving selected apps visibly open, not to guarantee ongoing enforcement after the locker exits.

## App icon and DMG packaging

The generated shield-and-fingerprint icon is included in `Resources/Assets.xcassets/AppIcon.appiconset`. See [`BUILD-DMG-GUIDE.md`](BUILD-DMG-GUIDE.md) for the Mac/Xcode steps. Run `./scripts/build-dmg.sh` on macOS to create an unsigned development DMG for local testing; public distribution requires Developer ID signing and notarization.
