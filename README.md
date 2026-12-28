# CahVeil

A macOS menu-bar app that locks the apps you choose. A locked app stays hidden, and only the CahVeil card shows, until you unlock it with Touch ID or your Mac password. Inspired by [MakLock](https://github.com/dutkiewiczmaciej/MakLock).

## Install (0.2.0)

Requires a Mac with Apple silicon (M1 or later) and macOS 13 or later. It does not run on Intel Macs.

1. Download `CahVeil-0.2.0.dmg` from [Releases](https://github.com/ptahsohn/cahveil/releases), open it, and double-click CahVeil. It offers to install itself into Applications (into `~/Applications` for a standard user, which needs no admin password) and opens the installed copy. You can also drag it from the DMG window into Applications in Finder.
2. The build is ad-hoc signed and **not notarized**, so macOS blocks the first launch. Open it once with right-click > Open, or allow it under System Settings > Privacy & Security.
3. For full-screen protection, give CahVeil the control permission: on macOS 27.3 and later, Privacy & Security > **System & App Protection Override** > add CahVeil > **Choose Apps** > add each app you protect, set to **Always**. Avoid the full override. On earlier macOS, turn CahVeil on under Accessibility.
4. A welcome window explains the rest. CahVeil has no Dock icon: it lives in the menu bar as a shield. Click it, choose Add, and pick an open app to protect. Opening CahVeil again while it runs opens Settings.

### Uninstall or start over

CahVeil keeps everything per user, outside the app, so deleting the app leaves your settings behind. It stores nothing in the Keychain. To erase it all, use **Settings › Reset CahVeil…** (needs Touch ID or your password), or quit CahVeil and run:

```bash
defaults delete com.cahveil.app; defaults delete com.cahvaultlock.app; rm -rf ~/Library/Application\ Support/CahVeil; tccutil reset All com.cahveil.app
```

| What | Where |
|---|---|
| Protected apps, pause state, settings | `~/Library/Preferences/com.cahveil.app.plist` (and `com.cahvaultlock.app.plist` from the old name) |
| Security event history | `~/Library/Application Support/CahVeil/events.sqlite` |
| Permissions | macOS privacy database (System & App Protection Override or Accessibility) |

Each new unsigned build counts as a new app to macOS: after updating, remove CahVeil from the permission list and add it again.

## Design documents

- [ARCHITECTURE.md](ARCHITECTURE.md): revised architecture with the Security Policy Engine
- [docs/ROADMAP.md](docs/ROADMAP.md): combined roadmap and settled decisions
- [docs/FEATURE-SPECS.md](docs/FEATURE-SPECS.md): feature specifications F-01 to F-18
- [docs/DATA-MODELS.md](docs/DATA-MODELS.md): data models, storage and migration
- [docs/SECURITY-STATES.md](docs/SECURITY-STATES.md): security-state diagrams
- [docs/TEST-PLAN.md](docs/TEST-PLAN.md): test plan and release gates
- [REVIEW.md](REVIEW.md): code review of 0.1.0

## Current implementation status

Version 0.2.0, milestone 0.2 in progress. Implemented so far:

- **Security Policy Engine** (`Sources/CahVeil/Policy`): a pure, deterministic state machine that makes every lock decision. The engine tests include a randomized invariant run over 10 000 event sequences (SECURITY-STATES I-1 to I-6, plus "every lock change is recorded") and a byte-for-byte replay of a recorded session.
- **Hidden-app lock:** a locked app is kept hidden and only the CahVeil unlock card shows. Typing, Cmd+N and the app's menus cannot reach a hidden app.
- **Fail closed:** locking no longer depends on finding a window.
- **Lifecycle:** launch, activation, startup scan of running apps, termination, and "quit but still running" (Messages, Mail).
- **Relock when you leave** (0.2, F-09.1 to F-09.3): every unlocked app locks when the Mac sleeps, locks its screen, starts the screen saver or switches user, and after 5 minutes without keyboard, mouse or trackpad use (Settings: 1 to 30 minutes, or Never). Watching a video or being on a call without touching the Mac counts as idle: the app is hidden, not quit. A pause is not ended by any of these.
- **Opens at login** (0.2, F-10.1 and F-10.2): on by default for a copy in an Applications folder, and every protected app already running is locked when CahVeil opens. Turning it off in Settings needs Touch ID or your password. It can also be switched off in System Settings › General › Login Items, which CahVeil cannot prevent; it then shows a warning in Settings and does not add itself back.
- **Authenticated quit, pause (15 min / 1 h / until login) and delist**, one persisted protection flag, and a 5-minute unlocked settings session.
- **Safety net:** emergency key ⌃⌥⇧⌘U removes the lock screen without unlocking; Finder, System Settings, Terminal, Activity Monitor and others can never be locked; the lock card collapses after 60 s.
- Security events go to the unified log (subsystem `com.cahveil.app`) and, from 0.2, to the **Security Events store** (`~/Library/Application Support/CahVeil/events.sqlite`, F-11): written off the lock path, allow-listed details only, kept 90 days and at most 10 000 events, with erase-all. There is no screen for it yet (history screen is 0.3).

The manual bypass suite B-01 to B-15 passed on one and two displays on 0.1 ([results](docs/test-runs/2026-12-21-0.1-bypass-run.md)). Not yet tested by hand on 0.2.0: B-24 (first launch on a new standard account), B-26 (Reset) and B-34 (a restart that stops halfway), all in [docs/TEST-PLAN.md](docs/TEST-PLAN.md#5-adversarial-bypass-suite).

Developer aid: Debug builds append every engine event and command to the file named by the `CVL_TRACE_FILE` environment variable. Development switches (this trace, `CVL_OPEN_PANEL`, the unit-test host check and launch-argument overrides of saved settings) exist only in Debug builds; CI builds Release on every pull request and fails if any of them survive (`scripts/check-release-build.sh`).

## Important limitations

1. CahVeil is a privacy layer running as your user, not OS-enforced access control. Anyone who can run commands as you, an administrator, or someone with your Mac password can get past it.
2. Notification banners from protected apps still show their content (see F-14 in the specs).
3. CahVeil opens at login, but macOS starts login items and reopens your windows in no fixed order. A protected app can be on screen for a moment before CahVeil is up and locks it. Log out, restart and shut down close CahVeil without Touch ID; cancelling in an app's save dialog leaves CahVeil running. If the restart stops later, after CahVeil has quit, it opens again after about 5 seconds, and protected apps can be opened during that gap. There is no recovery after a kill yet (0.3).
4. Authentication uses macOS `deviceOwnerAuthentication`: Touch ID with the Mac login password as fallback. A separate CahVeil password is planned for 0.4.
5. Builds are ad-hoc signed, not notarized.
6. With "Relock when switching away" off, a second protected app may not open while another one is unlocked. It stays locked. Leave that setting on (the default) to avoid this.

## Build

Requires macOS 13+, Xcode 15+, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
git clone https://github.com/ptahsohn/cahveil.git
cd cahveil
xcodegen generate
open CahVeil.xcodeproj
```

Select the CahVeil scheme and build. For development, run locally from Xcode. Do not distribute until signing, notarization, permission prompts, recovery and bypass-resistance testing are complete.

## Full-screen protection

macOS cannot always hide an app, for example some full-screen windows. CahVeil's keyboard guard then drops every keystroke, click and scroll aimed at a locked app, and covers the screen under the lock card. The guard needs **Accessibility** access (System Settings > Privacy & Security > Accessibility); click "Set Up…" in the CahVeil menu bar panel. On macOS 27.3 and later this permission lives in Privacy & Security > System & App Protection Override: add CahVeil, pick "Choose Apps", add each app you protect and set it to Always. Avoid the full override. The panel and Settings show whether the guard is on. Without it, CahVeil still hides and covers apps, but a window macOS refuses to hide could still receive typing. Because local builds are ad-hoc signed, macOS treats each new build as a different app: after installing a new DMG, remove CahVeil from the Accessibility list and add it again.

## Updates

CahVeil asks GitHub once a day whether there is a newer release. If there is, it downloads quietly, checks that the file carries CahVeil's own signature, and puts a dot on the shield. Press **Restart** in the panel to install it, with Touch ID or your password. For a release without a signature the button is **Download** and opens the DMG in your browser; quit CahVeil and open the DMG to install it. The first launch of a new version shows a What's New window once. Turn **Automatic updates** off in Settings to stay on your version: CahVeil then contacts GitHub only when you press Check Now. The check and the download send no identifier, and they are the only network requests CahVeil makes.

## Privacy modes

A locked app stays hidden, so it never shows on screen, in Mission Control or in App Exposé. **Card only** (default) shows just the CahVeil unlock card, on the Space where you opened the app (swipe to another Space and it closes, with the app still locked; open the app again and it comes back); the app comes back only after Touch ID or your password. **Blackout** also covers every display. If an app refuses to hide, CahVeil switches to Blackout on its own, and back to Card only once the app has stayed hidden for about 3 seconds. Touch ID works inside the card; "Use Password" opens the macOS password dialog above the card. Clicking the app in the Dock, a notification, Cmd+Tab or `open -a` re-hides it straight away, and switching to another app leaves the card in place until you unlock or choose Not Now. (The earlier frosted "Veil" mode was retired; saved apps that used it now use Card only.)

## License

CahVeil is released under the [MIT License](LICENSE). MakLock's own MIT license is kept in `THIRD_PARTY_MAKLOCK_LICENSE.txt`.

## Design and source reference

The uploaded MakLock archive is MIT-licensed. CahVeil is a clean-room project scaffold informed by its architectural ideas, not a copy of its existing full-screen overlay implementation. The original MIT license is retained in `THIRD_PARTY_MAKLOCK_LICENSE.txt`; preserve the original copyright and license notice if redistributing any copied MakLock code. No upstream source files are copied into this scaffold.

## Build configuration note

The included `project.yml` is an XcodeGen project specification. Run `xcodegen generate` to produce `CahVeil.xcodeproj`. The generated project is not committed.

## Menu-bar and quit behaviour

CahVeil runs as a menu-bar utility without a Dock icon. Clicking its icon opens a panel with the protected apps, privacy mode, relock switch, Pause and the keyboard guard status; changes that loosen protection need Touch ID or your password. Right-click the icon for the classic menu, which shows the protection status and offers Settings, Pause (15 minutes, 1 hour, until next login) or Resume, and Quit. Quitting asks whether to keep all selected apps hidden and then requires Touch ID or your password. If any selected app cannot be hidden, CahVeil stays running and reports it. Pausing, resuming and delisting an app also require authentication; adding an app does not.

macOS hiding is not an access-control boundary after CahVeil exits. The recovery agent planned for 0.3 relaunches it after an unexpected exit.

## App icon and DMG packaging

The generated shield-and-fingerprint icon is included in `Resources/Assets.xcassets/AppIcon.appiconset`. See [`BUILD-DMG-GUIDE.md`](BUILD-DMG-GUIDE.md) for the Mac/Xcode steps. Run `./scripts/build-dmg.sh` on macOS to create an unsigned development DMG for local testing; public distribution requires Developer ID signing and notarization.
