# Build a CahVeil DMG on your Mac

This project must be built on macOS with Xcode. The included script creates an **unsigned development DMG** for local testing, not a public release.

## 1. Install prerequisites

1. Install Xcode from the Mac App Store.
2. Open Xcode once and complete its first-launch setup and licence prompts.
3. Open Terminal and run:

   ```bash
   xcode-select --install
   brew install xcodegen
   ```

4. Verify:

   ```bash
   xcodebuild -version
   xcodegen --version
   ```

## 2. Extract and open the project

Extract the updated `CahVeil-starter-with-icon.zip` to a folder such as `/Volumes/Storage/Dev/Projects/CahVaultLock`. In Terminal, change into the folder containing `project.yml`:

```bash
cd /Volumes/Storage/Dev/Projects/CahVaultLock
xcodegen generate
open CahVeil.xcodeproj
```

In Xcode, select the `CahVeil` scheme and your Mac as the run destination. Choose **Product → Build** or press **Command-B**. Fix any compile errors before proceeding. The project has not been compiled against your exact macOS/Xcode installation in this environment.

## 3. Create the DMG

Quit any running CahVeil instance. In Terminal, from the same project folder, run:

```bash
./scripts/build-dmg.sh
```

Or specify a version:

```bash
./scripts/build-dmg.sh 0.2.0
```

For a release, raise both `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml` first: the script takes the version from its argument, but the build number only from `project.yml`. The published 0.2.0 is build 3, so the next release is build 4 or higher.

The script regenerates the Xcode project, builds a Release `.app`, and lays out the styled DMG window (light background with a glow, one centred icon, "Double-click CahVeil to open") with [dmgbuild](https://github.com/dmgbuild/dmgbuild), creating `dist/CahVeil-0.2.0.dmg` (ad-hoc signed). dmgbuild is pinned in `scripts/dmg-requirements.txt` and installed on first use into a project-local virtual environment, `.venv-dmg/` (git-ignored); it needs Python 3 and a network connection the first time. The window art comes from `scripts/make-dmg-background.swift` → `Resources/dmg/background.png` and `background@2x.png`; the layout is `scripts/dmg-settings.py`. The script uses /Applications/Xcode.app automatically if xcode-select points at the Command Line Tools.

## 4. Install and launch

1. Double-click the generated DMG.
2. Double-click CahVeil in its window and choose **Install**. It copies itself to Applications (or `~/Applications` on a standard account) and opens from there.
3. Eject the mounted DMG.

For testers, send `docs/TESTER-GUIDE.md` with the DMG: install, the Open Anyway step, what to try, and how to remove CahVeil.

The app is ad-hoc signed, not Developer ID signed or notarized. A DMG you build yourself on this Mac carries no quarantine flag, so it normally opens without a warning. If the DMG is copied to another Mac (download, AirDrop, chat), Gatekeeper blocks the first launch: open the app once, dismiss the warning, then go to **System Settings → Privacy & Security**, scroll to Security and click **Open Anyway** for CahVeil (macOS 15 and later no longer accept Control-click → Open). Do not disable Gatekeeper globally. Accessibility and other privacy permissions are tied to the signature, so after each ad-hoc rebuild you may need to remove and re-add CahVeil in Privacy & Security → Accessibility.

## 5. Public distribution later

To distribute CahVeil to other Macs, use a unique bundle identifier, an Apple Developer ID Application certificate, hardened runtime, correct code signing of nested code, Apple's notarization service, and ticket stapling before creating the DMG. This requires an Apple Developer account and signing credentials. Keep credentials in Keychain / `notarytool` secure storage; never put passwords in scripts or chat.

## Icon

The generated shield-and-fingerprint artwork is included in `Resources/Assets.xcassets/AppIcon.appiconset`. Xcode compiles this asset catalog as the `AppIcon` application icon. The PNG master is also included as `Resources/CahVeil-AppIcon-1024.png`.

## Security status

This is an early development scaffold, not a security-hardened release. Test window tracking, Accessibility behaviour, authentication lifecycle, recovery, bypass resistance, signing and notarization on your Mac before relying on it for sensitive material.
