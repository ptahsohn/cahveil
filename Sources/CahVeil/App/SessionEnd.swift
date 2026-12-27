import AppKit
import Carbon

/// Log out, restart and shut down (F-10.9). macOS asks every app to quit first, and an app
/// that refuses stops the restart, so CahVeil lets these through without Touch ID.
/// macOS quits ordinary apps before menu-bar apps, so cancelling in a save dialog normally
/// happens before CahVeil is asked at all. If the restart stops after CahVeil has quit
/// (another menu-bar app refuses), CahVeil opens again.
enum SessionEnd: String {
    case logOut, restart, shutDown

    /// How long after quitting CahVeil opens again if the session is still there. Apps can
    /// be opened unlocked during this gap, so it is short; a real log out ends the wait.
    static let reopenDelay = 5

    /// Reads the reason macOS puts on its quit event. Quit All, Cmd+Q and a plain quit
    /// from another app carry none of these and still need authentication.
    init?(quitEvent event: NSAppleEventDescriptor?) {
        guard let event, event.eventClass == AEEventClass(kCoreEventClass), event.eventID == AEEventID(kAEQuitApplication),
              let reason = event.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) else { return nil }
        switch reason.typeCodeValue {
        case OSType(kAELogOut), OSType(kAEReallyLogOut): self = .logOut
        case OSType(kAEShowRestartDialog), OSType(kAERestart): self = .restart
        case OSType(kAEShowShutdownDialog), OSType(kAEShutDown): self = .shutDown
        default: return nil
        }
    }

    /// Arguments for /bin/sh. The path is passed as an argument, so it needs no quoting.
    /// If the path is gone (a quarantined copy runs from a temporary App Translocation
    /// path that ends with the process), macOS finds CahVeil by its bundle identifier.
    static func reopenArguments(appPath: String) -> [String] {
        ["-c", "sleep \(reopenDelay); /usr/bin/open -g \"$0\" || exec /usr/bin/open -g -b com.cahveil.app", appPath]
    }

    static func scheduleReopen() {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = reopenArguments(appPath: Bundle.main.bundlePath)
        try? shell.run() // outlives CahVeil; macOS ends it with the session
    }
}
