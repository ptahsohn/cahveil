import AppKit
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
let others = cvlWindows(pid: cvlPid).filter { $0.layer != 101 && $0.layer != 0 && $0.layer != 25 }.count
check("Card only", others == 0, "other CahVeil overlays=\(others)")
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

// F-01.8 (revised): switching to Finder keeps the app hidden and the card in place
NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate()
pause(2)
let cardsAfter = cvlWindows(pid: cvlPid).filter { $0.layer == 101 }.count
check("F-01.8 switch away", textEdit()?.isHidden == true && cardsAfter == 1, "hidden=\(textEdit()?.isHidden ?? false) cards=\(cardsAfter)")

// B-06 style: activate again after abandoning -> locks again
textEdit()?.activate(); pause(2)
check("B-06 relock after abandon", textEdit()?.isHidden == true && cvlWindows(pid: cvlPid).contains { $0.layer == 101 },
      "hidden=\(textEdit()?.isHidden ?? false)")

// Clean up
cvl.terminate(); pause(1)
if !wasRunning { textEdit()?.unhide(); _ = textEdit()?.terminate() }
print("\n\(results.filter { $0.1 }.count)/\(results.count) checks passed")
