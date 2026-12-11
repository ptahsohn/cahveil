import AppKit
import ApplicationServices
import CoreGraphics

/// Keyboard and mouse filter for locked apps (F-01.9). Hiding is the first line of
/// defence, but macOS ignores `hide()` for some windows (full-screen apps in their own
/// Space). This active event tap drops every key, click and scroll whose target is a
/// locked app's process, so a window that slips past the lock still gets no input.
///
/// Needs the Accessibility permission (an active, filtering tap). Fail-safes, because a
/// bug here could block the keyboard:
/// - Only events aimed at a locked app's PID are dropped; everything else passes.
/// - The emergency key (⌃⌥⇧⌘U) and anything aimed at CahVeil or the system
///   authentication dialog always pass.
/// - If macOS disables the tap for being slow, it is re-enabled; after 3 disables in
///   10 s it stays off and the runtime falls back to cover-and-exit-full-screen.
/// - A watchdog checks the permission every 2 s and removes the tap the moment it is
///   revoked (a live tap without permission can freeze input).
/// - The tap lives in CahVeil's process, so it disappears if CahVeil quits or crashes.
@MainActor
final class InputGuard {
    static let shared = InputGuard()

    enum Status: Equatable { case off, running, needsPermission, failed }
    private(set) var status: Status = .off
    var onStatusChange: ((Status) -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var watchdog: Timer?
    private var recentDisables: [Date] = []

    /// PIDs whose input is dropped. Read from the tap callback, which runs on the main run loop.
    nonisolated(unsafe) static var lockedPIDs: Set<pid_t> = []
    nonisolated(unsafe) static var exemptPIDs: Set<pid_t> = [getpid()]
    nonisolated(unsafe) fileprivate static var tapRef: CFMachPort?
    nonisolated(unsafe) fileprivate static var disabledByTimeout = false

    static var isPermitted: Bool { AXIsProcessTrusted() }

    /// macOS 27.3 moved this permission from Accessibility to
    /// "System & App Protection Override", with a per-app "Choose Apps" option.
    static var usesProtectionOverridePane: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    }

    static var setupInstructions: String {
        usesProtectionOverridePane
            ? "In Privacy & Security > System & App Protection Override, add CahVeil, choose \u{201C}Choose Apps\u{201D}, add each app you protect and set it to Always. Avoid the full override."
            : "In Privacy & Security > Accessibility, turn on CahVeil."
    }

    /// Shows the macOS permission prompt and opens the right Settings pane. Only on a user click.
    static func requestPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        // The old Accessibility deep link goes nowhere on 27.3, so open Privacy & Security there.
        let link = usesProtectionOverridePane
            ? "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
            : "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }

    func start() {
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        check()
    }

    func setLocked(_ pids: Set<pid_t>) {
        Self.lockedPIDs = pids
    }

    private func check() {
        if Self.disabledByTimeout {
            Self.disabledByTimeout = false
            let now = Date()
            recentDisables = recentDisables.filter { now.timeIntervalSince($0) < 10 } + [now]
            if recentDisables.count >= 3 { removeTap(); set(.failed); return }
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        }
        guard Self.isPermitted else {
            removeTap()
            set(.needsPermission)
            return
        }
        if status == .failed { return }
        if tap == nil { installTap() }
    }

    private func installTap() {
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged,
                                    .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                    .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged,
                                    .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        // The annotated session tap fills in the target process of every event.
        guard let tap = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask,
                                          callback: inputGuardCallback, userInfo: nil) else {
            set(.failed)
            return
        }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        Self.tapRef = tap
        set(.running)
    }

    private func removeTap() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        CFMachPortInvalidate(tap)
        self.tap = nil
        source = nil
        Self.tapRef = nil
    }

    private func set(_ new: Status) {
        guard new != status else { return }
        status = new
        onStatusChange?(new)
    }
}

/// Kept tiny: macOS disables taps whose callback is slow.
private func inputGuardCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        // Re-enabled (with a limit) by the watchdog; never drop anything meanwhile.
        if type == .tapDisabledByTimeout { InputGuard.disabledByTimeout = true }
        return Unmanaged.passUnretained(event)
    }
    let locked = InputGuard.lockedPIDs
    guard !locked.isEmpty else { return Unmanaged.passUnretained(event) }
    let target = pid_t(event.getIntegerValueField(.eventTargetUnixProcessID))
    guard locked.contains(target), !InputGuard.exemptPIDs.contains(target) else {
        return Unmanaged.passUnretained(event)
    }
    // The emergency recovery key must always work.
    let emergency: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
    if event.flags.contains(emergency) { return Unmanaged.passUnretained(event) }
    return nil
}
