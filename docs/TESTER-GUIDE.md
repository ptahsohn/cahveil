# CahVeil 0.2.0 – tester guide

Thanks for testing CahVeil. It locks the Mac apps you choose (WhatsApp, Messages, Notes…) behind Touch ID or your Mac password. This is a test build: it is not notarized by Apple, so macOS warns you the first time. That is expected.

**You need:** a Mac with Apple silicon (M1 or later; not Intel) and macOS 13 or later (Touch ID optional), and about 5 minutes.

## Install

1. Open **CahVeil-0.2.0.dmg** and double-click **CahVeil** in the window that appears.
2. macOS says it cannot check CahVeil for malicious software. Click **Done** (not Move to Bin).
3. Open **System Settings › Privacy & Security**, scroll down to the message about CahVeil, and click **Open Anyway**. Enter your Mac password if asked (on a standard account, an administrator's).
4. Double-click **CahVeil** in the DMG again and click **Open**, then **Install**. CahVeil copies itself to Applications (or to Applications in your home folder on a standard account) and opens from there. If macOS warns once more, repeat step 3.
5. Eject the DMG.

## Set up (the welcome window walks you through it)

1. CahVeil has **no Dock icon**. It lives in the menu bar as a shield at the top right. Click it for settings; right-click for the menu.
2. **Keyboard protection:** System Settings › Privacy & Security › **System & App Protection Override** › add CahVeil › **Choose Apps** › add each app you protect › **Always**. Do not choose the full override. (On macOS before 27.3 this is **Accessibility**.)
3. Click the shield › **Add running app** and pick an open app.

## What to try

- Switch to a protected app: only the CahVeil card shows; unlock with Touch ID or **Use Password**.
- Switch away and back: it locks again. It also locks when the Mac sleeps, shows the screen saver, or sits idle for 5 minutes (change this in Settings). Try full screen, a second display, Cmd+Tab, Spotlight.
- Log out or restart: CahVeil opens by itself and your protected apps are locked.
- Quitting CahVeil, pausing, or removing an app asks for Touch ID or your password.
- **Stuck?** Press **Control-Option-Shift-Command-U**: CahVeil's covers disappear and your apps stay locked.

**Known issue:** with "Relock when switching away" off, a second protected app may not open while another one is unlocked. It stays locked. Leave that setting on to avoid this.

Please note your Mac model, macOS version, what you did, what you expected and what happened. A screenshot helps.

## Remove CahVeil afterwards

1. Click the shield › **Settings** › **Reset CahVeil…** and authenticate. This erases CahVeil's settings, history and permissions. *(Or quit CahVeil from its menu and run the command below.)*
2. Quit CahVeil from its menu (it asks for Touch ID or your password).
3. Drag **CahVeil** from Applications (or `~/Applications`) to the Bin.

Command-line clean-up, run after quitting CahVeil:

```
defaults delete com.cahveil.app; defaults delete com.cahvaultlock.app; rm -rf ~/Library/Application\ Support/CahVeil; tccutil reset All com.cahveil.app
```

CahVeil stores nothing in the Keychain and installs no helpers. It adds itself to your login items; moving it to the Bin removes that too, or switch it off under System Settings › General › Login Items.
