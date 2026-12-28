import XCTest
@testable import CahVeil

/// T-EVT-05: every fallback cover that is logged as up is logged as ended, once, with why.
final class FallbackCoverLogTests: XCTestCase {
    private let ref = AppRef(bundleIdentifier: "net.whatsapp.WhatsApp", pid: 100, displayName: "WhatsApp")
    private var id: String { ref.bundleIdentifier }

    private func state(_ lock: AppLockState? = .locked, mode: ProtectionMode = .active,
                       listed: Bool = true, curtain: Bool = false) -> PolicyState {
        var state = PolicyState(mode: mode)
        if listed { state.policies[id] = AppPolicy(bundleIdentifier: id, displayName: "WhatsApp", appearance: .minimal, relockOnSwitch: true) }
        if let lock { state.apps[id] = AppRuntime(ref: ref, lock: lock) }
        if curtain { state.curtainApp = id }
        return state
    }

    private func cleared(_ reason: String) -> SecurityEventRecord { .init(.degradedCleared, id, ["reason": reason]) }

    private func endReason(_ kind: FallbackCoverLog.Kind, _ state: PolicyState) -> [SecurityEventRecord] {
        var log = FallbackCoverLog()
        _ = log.began(kind, id)
        return log.sync(kind, stillUp: [], state: state)
    }

    func testCoverIsLoggedOnceWhenItGoesUp() {
        var log = FallbackCoverLog()
        XCTAssertEqual(log.began(.card, id), .init(.degradedEntered, id, ["reason": "hideFailed"]))
        XCTAssertNil(log.began(.card, id))
        XCTAssertEqual(log.began(.background, id), .init(.degradedEntered, id, ["reason": "backgroundHideFailed"]))
    }

    func testAppHiddenEndsTheCoverOnce() {
        var log = FallbackCoverLog()
        _ = log.began(.card, id)
        XCTAssertEqual(log.ended(.card, id, reason: FallbackCoverLog.Kind.card.hiddenReason), cleared("appHidden"))
        XCTAssertNil(log.ended(.card, id, reason: "appHidden"))
        XCTAssertEqual(log.sync(.card, stillUp: [], state: state()), [])
    }

    func testNothingIsLoggedWhileTheCoverStaysUp() {
        var log = FallbackCoverLog()
        _ = log.began(.card, id)
        XCTAssertEqual(log.sync(.card, stillUp: [id], state: state(curtain: true)), [])
        XCTAssertEqual(log.sync(.card, stillUp: [], state: state()), [cleared("dismissed")])
    }

    func testEndReasonsForBothKinds() {
        for kind in FallbackCoverLog.Kind.allCases {
            XCTAssertEqual(endReason(kind, state(.unlocked(at: Date()))), [cleared("unlocked")])
            XCTAssertEqual(endReason(kind, state(.locked)), [cleared("dismissed")])
            XCTAssertEqual(endReason(kind, state(nil)), [cleared("appQuit")])
            XCTAssertEqual(endReason(kind, state(mode: .paused(until: nil))), [cleared("paused")])
            XCTAssertEqual(endReason(kind, state(nil, listed: false)), [cleared("delisted")])
        }
        XCTAssertEqual(endReason(.background, state(curtain: true)), [cleared("cardShown")])
    }

    func testNeverLoggedAsEndedWithoutHavingStarted() {
        var log = FallbackCoverLog()
        XCTAssertEqual(log.sync(.card, stillUp: [], state: state()), [])
        XCTAssertNil(log.ended(.background, id, reason: "unlocked"))
        XCTAssertEqual(log.endAll(reason: "cahveilQuit"), [])
    }

    func testQuittingCahVeilEndsEveryCover() {
        var log = FallbackCoverLog()
        _ = log.began(.card, id)
        _ = log.began(.background, "com.apple.Notes")
        XCTAssertEqual(log.endAll(reason: "cahveilQuit"), [
            cleared("cahveilQuit"), .init(.degradedCleared, "com.apple.Notes", ["reason": "cahveilQuit"]),
        ])
        XCTAssertEqual(log.endAll(reason: "cahveilQuit"), [])
    }
}
