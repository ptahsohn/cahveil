import AppKit
import ApplicationServices
// Automated smoke checks for the parts of the bypass suite that need no keystrokes.
// Uses TextEdit as the protected app. Usage: smoke <path-to-CahVeil-binary> <trace-file>
func pause(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }
func textEdit() -> NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").first }
func cvlWindows(pid: pid_t) -> [(layer: Int, w: Double)] {
    let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
    return rows.filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid }
        .map { (($0[kCGWindowLayer as String] as? Int) ?? 0, (($0[kCGWindowBounds as String] as? [String: Double])?["Width"]) ?? 0) }
}
func systemAuthDialogVisible() -> Bool {
    let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
    return rows.contains { ($0[kCGWindowOwnerName as String] as? String) == "coreautha" && ($0[kCGWindowLayer as String] as? Int) == 1000 }
}
var results: [(String, Bool, String)] = []
func check(_ id: String, _ ok: Bool, _ note: String) { results.append((id, ok, note)); print(ok ? "PASS" : "FAIL", id, note) }

let wasRunning = textEdit() != nil
let policy = #"[{"bundleIdentifier":"com.apple.TextEdit","displayName":"TextEdit","isEnabled":true,"privacyMode":"minimal","relockOnSwitch":true,"excludedWindowIdentifiers":[]}]"#
let hex = Data(policy.utf8).map { String(format: "%02x", $0) }.joined()
let cvl = Process()
cvl.executableURL = URL(fileURLWithPath: CommandLine.arguments[1])
cvl.arguments = ["-cahveil.protectedApplications", "<\(hex)>"]
cvl.environment = ["CVL_TRACE_FILE": CommandLine.arguments[2]]
try! cvl.run(); pause(2.5)
let cvlPid = cvl.processIdentifier

// S1 / B-07: open -a launches TextEdit -> hidden
let open = { () -> Void in let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-a", "TextEdit"]; try! p.run(); p.waitUntilExit() }
open(); pause(2.5)
check("B-07 open -a", textEdit()?.isHidden == true, "TextEdit hidden=\(textEdit()?.isHidden ?? false)")
let cardUp = cvlWindows(pid: cvlPid).contains { $0.layer == 101 }
check("F-01 lock card", cardUp, "lock card on screen=\(cardUp)")
// Card only: no cover besides the card. TextEdit sometimes shows itself while launching;
// CahVeil then fails closed with a full cover (level 100) and removes it once TextEdit
// has stayed hidden for 3 one-second checks (CoverRecovery). Wait for that, up to 6 s.
func overlays() -> Int { cvlWindows(pid: cvlPid).filter { $0.layer != 101 && $0.layer != 0 && $0.layer != 25 }.count }
let firstOverlays = overlays()
var others = firstOverlays
var waited = 0.0
while others > 0 && waited < 6 { pause(0.5); waited += 0.5; others = overlays() }
check("Card only", others == 0, firstOverlays == 0 ? "other CahVeil overlays=0"
      : "fallback cover seen, removed after \(waited)s; other CahVeil overlays=\(others)")
let systemDialog = systemAuthDialogVisible()
check("One prompt", !systemDialog, "system Touch ID dialog visible=\(systemDialog)")
let front = NSWorkspace.shared.frontmostApplication
check("F-01 not in front", front?.bundleIdentifier != "com.apple.TextEdit",
      "frontmost=\(front?.localizedName ?? "-") (the locked app must never be frontmost)")

// B-04: repeated activation -> still hidden, exactly one card
for _ in 0..<5 { textEdit()?.activate(); pause(0.3) }
pause(1.5)
let cards = cvlWindows(pid: cvlPid).filter { $0.layer == 101 }.count
check("B-04 repeat activate", textEdit()?.isHidden == true && cards == 1, "hidden=\(textEdit()?.isHidden ?? false) cards=\(cards)")

// F-01.8: switching away keeps the app hidden and locked. The card stays on its own
// Space (it may or may not be visible from Finder's); B-06 checks it comes back.
NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate()
pause(2)
let cardsAfter = cvlWindows(pid: cvlPid).filter { $0.layer == 101 }.count
check("F-01.8 switch away", textEdit()?.isHidden == true && cardsAfter <= 1, "hidden=\(textEdit()?.isHidden ?? false) cards visible here=\(cardsAfter)")

// B-06 style: activate again after abandoning -> locks again
textEdit()?.activate(); pause(2)
let cardBack = cvlWindows(pid: cvlPid).filter { $0.layer == 101 }.count
check("B-06 card returns with the app", textEdit()?.isHidden == true && cardBack == 1,
      "hidden=\(textEdit()?.isHidden ?? false) cards=\(cardBack)")

// Clean up phase 1
cvl.terminate(); pause(1)
if !wasRunning { textEdit()?.unhide(); _ = textEdit()?.terminate(); pause(1.5) }

// Phase 2 / F-01.9: a full-screen app that macOS will not hide gets no keystrokes.
// Skipped if TextEdit was already open (never touch the user's own documents).
func axText(_ pid: pid_t) -> String? {
    var focused: CFTypeRef?, value: CFTypeRef?
    let app = AXUIElementCreateApplication(pid)
    guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
          AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXValueAttribute as CFString, &value) == .success else { return nil }
    return value as? String
}
func setFullScreen(_ pid: pid_t, _ on: Bool) {
    var value: CFTypeRef?
    let app = AXUIElementCreateApplication(pid)
    guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
          let windows = value as? [AXUIElement] else { return }
    for w in windows { AXUIElementSetAttributeValue(w, "AXFullScreen" as CFString, on ? kCFBooleanTrue : kCFBooleanFalse) }
}
if wasRunning || !AXIsProcessTrusted() {
    print("SKIP F-01.9 full screen (TextEdit was already open, or this shell lacks Accessibility)")
} else {
    let doc = FileManager.default.temporaryDirectory.appendingPathComponent("cahveil-smoke-\(getpid()).txt")
    try! "smoke".write(to: doc, atomically: true, encoding: .utf8)
    let o = Process(); o.executableURL = URL(fileURLWithPath: "/usr/bin/open"); o.arguments = ["-a", "TextEdit", doc.path]
    try! o.run(); o.waitUntilExit(); pause(2.5)
    if let te = textEdit() {
        setFullScreen(te.processIdentifier, true); pause(3)
        let cvl2 = Process()
        cvl2.executableURL = URL(fileURLWithPath: CommandLine.arguments[1])
        cvl2.arguments = ["-cahveil.protectedApplications", "<\(hex)>"]
        cvl2.environment = ["CVL_TRACE_FILE": CommandLine.arguments[2]]
        try! cvl2.run(); pause(3)
        te.activate(); pause(2.5)
        let trace = (try? String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8)) ?? ""
        check("F-01.9 keyboard guard on", trace.contains("inputGuard running"), "guard running=\(trace.contains("inputGuard running"))")
        let covered = te.isHidden || cvlWindows(pid: cvl2.processIdentifier).contains { $0.layer == 100 }
        let card = cvlWindows(pid: cvl2.processIdentifier).contains { $0.layer == 101 }
        check("F-01.9 full screen covered", covered && card, "hidden=\(te.isHidden) cover/card=\(covered)/\(card)")
        // Type straight at TextEdit's process (never at whatever app is in front).
        // These events still pass through session event taps, so the guard must drop them.
        for _ in 0..<3 {
            CGEvent(keyboardEventSource: nil, virtualKey: 6, keyDown: true)?.postToPid(te.processIdentifier)
            CGEvent(keyboardEventSource: nil, virtualKey: 6, keyDown: false)?.postToPid(te.processIdentifier)
            pause(0.1)
        }
        pause(0.8)
        let text = axText(te.processIdentifier) ?? "(unreadable)"
        check("F-01.9 no keystrokes", !text.contains("z"), "document text=\"\(text.prefix(20))\"")
        // Control: once CahVeil has quit, the same keys must arrive (proves the check can fail).
        cvl2.terminate(); pause(1)
        te.unhide(); pause(0.8)
        for _ in 0..<3 {
            CGEvent(keyboardEventSource: nil, virtualKey: 6, keyDown: true)?.postToPid(te.processIdentifier)
            CGEvent(keyboardEventSource: nil, virtualKey: 6, keyDown: false)?.postToPid(te.processIdentifier)
            pause(0.1)
        }
        pause(0.8)
        let after = axText(te.processIdentifier) ?? "(unreadable)"
        print("INFO control without CahVeil: document text=\"\(after.prefix(20))\" (keys \(after.contains("z") ? "arrive" : "did not arrive"); if they did not, the check above proves nothing)")
        setFullScreen(te.processIdentifier, false); pause(1.5)
        te.unhide(); _ = te.forceTerminate()
    }
    try? FileManager.default.removeItem(at: doc)
}
print("\n\(results.filter { $0.1 }.count)/\(results.count) checks passed")
