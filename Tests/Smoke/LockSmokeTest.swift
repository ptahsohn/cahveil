import AppKit
// Automated smoke checks for the parts of the bypass suite that need no keystrokes.
// Uses TextEdit as the protected app. Usage: smoke <path-to-CahVaultLock-binary> <trace-file>
func pause(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }
func textEdit() -> NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").first }
func cvlWindows(pid: pid_t) -> [(layer: Int, w: Double)] {
    let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
    return rows.filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid }
        .map { (($0[kCGWindowLayer as String] as? Int) ?? 0, (($0[kCGWindowBounds as String] as? [String: Double])?["Width"]) ?? 0) }
}
var results: [(String, Bool, String)] = []
func check(_ id: String, _ ok: Bool, _ note: String) { results.append((id, ok, note)); print(ok ? "PASS" : "FAIL", id, note) }

let wasRunning = textEdit() != nil
let policy = #"[{"bundleIdentifier":"com.apple.TextEdit","displayName":"TextEdit","isEnabled":true,"privacyMode":"balanced","relockOnSwitch":true,"excludedWindowIdentifiers":[]}]"#
let hex = Data(policy.utf8).map { String(format: "%02x", $0) }.joined()
let cvl = Process()
cvl.executableURL = URL(fileURLWithPath: CommandLine.arguments[1])
cvl.arguments = ["-cahvaultlock.protectedApplications", "<\(hex)>"]
cvl.environment = ["CVL_TRACE_FILE": CommandLine.arguments[2]]
try! cvl.run(); pause(2.5)
let cvlPid = cvl.processIdentifier

// S1 / B-07: open -a launches TextEdit -> hidden
let open = { () -> Void in let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-a", "TextEdit"]; try! p.run(); p.waitUntilExit() }
open(); pause(2.5)
check("B-07 open -a", textEdit()?.isHidden == true, "TextEdit hidden=\(textEdit()?.isHidden ?? false)")
let cardUp = cvlWindows(pid: cvlPid).contains { $0.layer == 1001 }
check("F-01 lock card", cardUp, "lock card on screen=\(cardUp)")
check("F-01 focus", NSWorkspace.shared.frontmostApplication?.processIdentifier == cvlPid,
      "frontmost=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "-")")

// B-04: repeated activation -> still hidden, exactly one card
for _ in 0..<5 { textEdit()?.activate(); pause(0.3) }
pause(1.5)
let cards = cvlWindows(pid: cvlPid).filter { $0.layer == 1001 }.count
check("B-04 repeat activate", textEdit()?.isHidden == true && cards == 1, "hidden=\(textEdit()?.isHidden ?? false) cards=\(cards)")

// F-01.8: switching to Finder (after settle time) removes card, app stays hidden
NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate()
pause(2)
let cardsAfter = cvlWindows(pid: cvlPid).filter { $0.layer >= 1000 }.count
check("F-01.8 switch away", textEdit()?.isHidden == true && cardsAfter == 0, "hidden=\(textEdit()?.isHidden ?? false) overlay windows=\(cardsAfter)")

// B-06 style: activate again after abandoning -> locks again
textEdit()?.activate(); pause(2)
check("B-06 relock after abandon", textEdit()?.isHidden == true && cvlWindows(pid: cvlPid).contains { $0.layer == 1001 },
      "hidden=\(textEdit()?.isHidden ?? false)")

// Clean up
cvl.terminate(); pause(1)
if !wasRunning { textEdit()?.unhide(); _ = textEdit()?.terminate() }
print("\n\(results.filter { $0.1 }.count)/\(results.count) checks passed")
