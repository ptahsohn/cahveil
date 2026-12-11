# Build a CahVaultLock DMG on your Mac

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

Extract the updated `CahVaultLock-starter-with-icon.zip` to a folder such as `/Volumes/Storage/Dev/Projects/CahVaultLock`. In Terminal, change into the folder containing `project.yml`:

```bash
cd /Volumes/Storage/Dev/Projects/CahVaultLock
xcodegen generate
open CahVaultLock.xcodeproj
```

In Xcode, select the `CahVaultLock` scheme and your Mac as the run destination. Choose **Product → Build** or press **Command-B**. Fix any compile errors before proceeding. The project has not been compiled against your exact macOS/Xcode installation in this environment.

## 3. Create the DMG

Quit any running CahVaultLock instance. In Terminal, from the same project folder, run:

```bash
./scripts/build-dmg.sh
```

Or specify a version:

```bash
./scripts/build-dmg.sh 0.1.0
```

The script regenerates the Xcode project, builds a Release `.app`, places it in a staging folder beside an `/Applications` shortcut, then uses Apple's `hdiutil` to create `dist/CahVaultLock-0.1.0.dmg` (ad-hoc signed). The script uses /Applications/Xcode.app automatically if xcode-select points at the Command Line Tools.

## 4. Install and launch

1. Double-click the generated DMG.
2. Drag `CahVaultLock.app` onto the Applications shortcut.
3. Eject the mounted DMG.
4. Open Applications and launch CahVaultLock.

The app is ad-hoc signed, not Developer ID signed or notarized. A DMG you build yourself on this Mac carries no quarantine flag, so it normally opens without a warning. If the DMG is copied to another Mac (download, AirDrop, chat), Gatekeeper blocks the first launch: open the app once, dismiss the warning, then go to **System Settings → Privacy & Security**, scroll to Security and click **Open Anyway** for CahVaultLock (macOS 15 and later no longer accept Control-click → Open). Do not disable Gatekeeper globally. Accessibility and other privacy permissions are tied to the signature, so after each ad-hoc rebuild you may need to remove and re-add CahVaultLock in Privacy & Security → Accessibility.

## 5. Public distribution later

To distribute CahVaultLock to other Macs, use a unique bundle identifier, an Apple Developer ID Application certificate, hardened runtime, correct code signing of nested code, Apple's notarization service, and ticket stapling before creating the DMG. This requires an Apple Developer account and signing credentials. Keep credentials in Keychain / `notarytool` secure storage; never put passwords in scripts or chat.

## Icon

The generated shield-and-fingerprint artwork is included in `Resources/Assets.xcassets/AppIcon.appiconset`. Xcode compiles this asset catalog as the `AppIcon` application icon. The PNG master is also included as `Resources/CahVaultLock-AppIcon-1024.png`.

## Security status

This is an early development scaffold, not a security-hardened release. Test window tracking, Accessibility behaviour, authentication lifecycle, recovery, bypass resistance, signing and notarization on your Mac before relying on it for sensitive material.
