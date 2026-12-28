import XCTest
@testable import CahVeil

/// Engine transition tests (TEST-PLAN §4.1, T-ENG-*). The engine is pure, so each
/// test builds a state, feeds events with explicit times and checks the commands.
final class SecurityPolicyEngineTests: XCTestCase {
    private let whatsapp = AppRef(bundleIdentifier: "net.whatsapp.WhatsApp", pid: 100, displayName: "WhatsApp")
    private let notes = AppRef(bundleIdentifier: "com.apple.Notes", pid: 200, displayName: "Notes")
    private let safari = AppRef(bundleIdentifier: "com.apple.Safari", pid: 300, displayName: "Safari")
    private let authAgent = AppRef(bundleIdentifier: "com.apple.coreautha", pid: 400, displayName: "coreautha", isRegular: false)
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private var counter = 0
    private func makeEngine(relockOnSwitch: Bool = true, mode: ProtectionMode = .active) -> SecurityPolicyEngine {
        counter = 0
        var engine = SecurityPolicyEngine(state: PolicyState(mode: mode)) { [unowned self] in
            self.counter += 1
            return UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", self.counter))!
        }
        _ = engine.handle(.configurationChanged([
            AppPolicy(bundleIdentifier: whatsapp.bundleIdentifier, displayName: "WhatsApp", appearance: .minimal, relockOnSwitch: relockOnSwitch),
            AppPolicy(bundleIdentifier: notes.bundleIdentifier, displayName: "Notes", appearance: .maximum, relockOnSwitch: relockOnSwitch),
        ]), at: t0)
        return engine
    }

    private func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }

    private func requestIDs(_ commands: [PolicyCommand]) -> [UUID] {
        commands.compactMap { if case .requestAuthentication(let id, _, _) = $0 { return id }; return nil }
    }

    private func unlock(_ engine: inout SecurityPolicyEngine, _ app: AppRef, at time: Date) {
        let commands = engine.handle(.appActivated(app), at: time)
        let request = requestIDs(commands).first!
        _ = engine.handle(.authCompleted(requestID: request, outcome: .success), at: time)
    }

    // T-ENG-01
    func testActivationOfLockedAppHidesShowsCurtainAndRequestsAuth() {
        var engine = makeEngine()
        let commands = engine.handle(.appActivated(whatsapp), at: t0)
        XCTAssertEqual(commands, [
            .hideApp(whatsapp),
            .presentCurtain(whatsapp, appearance: .minimal),
            .record(.init(.lockShown, whatsapp.bundleIdentifier)),
            .updateCard(.authenticating),
            .requestAuthentication(requestID: id(1), purpose: .unlockApp(bundleIdentifier: whatsapp.bundleIdentifier), reason: "unlock WhatsApp"),
            .scheduleTimer(.cardTimeout, at: t0.addingTimeInterval(60)),
        ])
        XCTAssertEqual(engine.state.curtainApp, whatsapp.bundleIdentifier)
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .authenticating(requestID: id(1)))
    }

    // T-ENG-02
    func testRepeatedActivationWhileAuthenticatingOnlyReHides() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        let commands = engine.handle(.appActivated(whatsapp), at: t0)
        XCTAssertEqual(commands, [.hideApp(whatsapp), .focusLockCard, .record(.init(.lockReasserted, whatsapp.bundleIdentifier))])
    }

    // T-ENG-03
    func testSuccessfulAuthUnlocksAndRestoresApp() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        let commands = engine.handle(.authCompleted(requestID: id(1), outcome: .success), at: t0)
        XCTAssertEqual(commands, [
            .dismissCurtain, .cancelTimer(.cardTimeout), .unhideAndActivate(whatsapp),
            .record(.init(.authSucceeded, whatsapp.bundleIdentifier)),
            .record(.init(.unlockGranted, whatsapp.bundleIdentifier)),
        ])
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .unlocked(at: t0))
        XCTAssertNil(engine.state.curtainApp)
    }

    // T-ENG-04
    func testStaleAuthResultIsIgnored() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        XCTAssertEqual(engine.handle(.authCompleted(requestID: id(99), outcome: .success), at: t0), [])
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .authenticating(requestID: id(1)))
    }

    // T-ENG-05 (revised): other apps coming forward change nothing. The locked app
    // stays hidden and the card stays until Not Now, unlock, or timeout.
    func testOtherAppActivationKeepsLockAndCard() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        for step in 1...5 {
            XCTAssertEqual(engine.handle(.appActivated(safari), at: t0.addingTimeInterval(Double(step))), [])
        }
        XCTAssertEqual(engine.state.curtainApp, whatsapp.bundleIdentifier)
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .authenticating(requestID: id(1)))
    }

    func testCardDismissalCancelsPendingAuthAndLateResultCannotUnlock() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        let commands = engine.handle(.lockCardDismissed, at: t0)
        XCTAssertTrue(commands.contains(.cancelAuthentication(requestID: id(1))))
        XCTAssertTrue(commands.contains(.dismissCurtain))
        XCTAssertTrue(commands.contains(.hideApp(whatsapp)))
        XCTAssertEqual(engine.handle(.authCompleted(requestID: id(1), outcome: .success), at: t0), [])
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .locked)
    }

    func testRepeatedDockClicksReHideAndRefocusCard() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        for step in 1...5 {
            let commands = engine.handle(.appActivated(whatsapp), at: t0.addingTimeInterval(Double(step) * 1.5))
            XCTAssertEqual(commands.prefix(2), [.hideApp(whatsapp), .focusLockCard])
        }
        XCTAssertEqual(engine.state.curtainApp, whatsapp.bundleIdentifier)
    }

    // Touch ID is cancelled by macOS when the card loses focus; returning to the app restarts it.
    func testReturningToLockedAppAfterCancelRestartsTouchID() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        _ = engine.handle(.authCompleted(requestID: id(1), outcome: .cancelled), at: t0)
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .locked)
        let commands = engine.handle(.appActivated(whatsapp), at: t0.addingTimeInterval(2))
        XCTAssertEqual(commands.prefix(2), [.hideApp(whatsapp), .focusLockCard])
        XCTAssertEqual(requestIDs(commands), [id(2)])
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .authenticating(requestID: id(2)))
    }

    func testTouchIDDialogHostDoesNotCancelAuthentication() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        XCTAssertEqual(engine.handle(.appActivated(authAgent), at: t0), [])
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .authenticating(requestID: id(1)))
    }

    // T-ENG-06
    func testShieldFailureKeepsAppHiddenAndEntersDegraded() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        let commands = engine.handle(.shieldFailed(bundleIdentifier: whatsapp.bundleIdentifier), at: t0)
        XCTAssertTrue(commands.contains(.hideApp(whatsapp)))
        XCTAssertTrue(commands.contains(.setDegraded(.shieldUnavailable)))
        XCTAssertEqual(engine.state.degraded, .shieldUnavailable)
        XCTAssertNotEqual(engine.lockState(of: whatsapp.bundleIdentifier), .unlocked(at: t0))
    }

    // T-ENG-32 / F-02.2: the degraded status ends once a lock card is drawn again.
    func testDrawnLockCardClearsDegraded() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        _ = engine.handle(.shieldFailed(bundleIdentifier: whatsapp.bundleIdentifier), at: t0)
        // The card closing, or time passing, proves nothing about the shield.
        _ = engine.handle(.timerFired(.cardTimeout), at: t0.addingTimeInterval(60))
        XCTAssertEqual(engine.state.degraded, .shieldUnavailable)

        _ = engine.handle(.appActivated(whatsapp), at: t0.addingTimeInterval(61))
        let lock = engine.lockState(of: whatsapp.bundleIdentifier)
        XCTAssertEqual(engine.handle(.shieldPresented(bundleIdentifier: whatsapp.bundleIdentifier), at: t0.addingTimeInterval(61)), [
            .setDegraded(nil),
            .record(.init(.degradedCleared, whatsapp.bundleIdentifier, ["reason": "lockCardShown"])),
        ])
        XCTAssertNil(engine.state.degraded)
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), lock)
        XCTAssertEqual(engine.state.curtainApp, whatsapp.bundleIdentifier)
    }

    // T-ENG-32: the normal case, a card drawn while nothing is degraded, changes nothing.
    func testDrawnLockCardWithoutDegradedDoesNothing() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        let before = engine.state
        XCTAssertEqual(engine.handle(.shieldPresented(bundleIdentifier: whatsapp.bundleIdentifier), at: t0), [])
        XCTAssertEqual(engine.state, before)
    }

    // T-ENG-07 / F-03.1: launch hides immediately, no window information needed.
    func testLaunchHidesProtectedApp() {
        var engine = makeEngine()
        XCTAssertEqual(engine.handle(.appLaunched(whatsapp), at: t0), [
            .hideApp(whatsapp), .record(.init(.appLaunchedProtected, whatsapp.bundleIdentifier)),
        ])
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .locked)
    }

    func testLateLaunchNotificationDoesNotResetPendingUnlock() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        XCTAssertEqual(engine.handle(.appLaunched(whatsapp), at: t0), [])
        _ = engine.handle(.authCompleted(requestID: id(1), outcome: .success), at: t0)
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .unlocked(at: t0))
    }

    func testLaunchOfUnprotectedAppDoesNothing() {
        var engine = makeEngine()
        XCTAssertEqual(engine.handle(.appLaunched(safari), at: t0), [])
    }

    // T-ENG-08
    func testStartupScanLocksRunningProtectedApps() {
        var engine = makeEngine()
        let commands = engine.handle(.startupScan([whatsapp, safari, notes]), at: t0)
        XCTAssertEqual(commands, [
            .hideApp(whatsapp), .record(.init(.startupScanLocked, whatsapp.bundleIdentifier)),
            .hideApp(notes), .record(.init(.startupScanLocked, notes.bundleIdentifier)),
        ])
    }

    func testStartupScanDoesNotRelockAlreadyUnlockedApp() {
        var engine = makeEngine()
        unlock(&engine, whatsapp, at: t0)
        XCTAssertEqual(engine.handle(.startupScan([whatsapp]), at: t0), [])
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .unlocked(at: t0))
    }

    // T-ENG-09
    func testWindowsClosedClearsUnlock() {
        var engine = makeEngine(relockOnSwitch: false)
        unlock(&engine, whatsapp, at: t0)
        _ = engine.handle(.appWindowsClosed(bundleIdentifier: whatsapp.bundleIdentifier), at: t0)
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .locked)
    }

    // T-ENG-10
    func testTerminationForgetsApp() {
        var engine = makeEngine()
        unlock(&engine, whatsapp, at: t0)
        _ = engine.handle(.appTerminated(bundleIdentifier: whatsapp.bundleIdentifier), at: t0)
        XCTAssertNil(engine.lockState(of: whatsapp.bundleIdentifier))
        // A relaunch with a new pid starts locked.
        let relaunched = AppRef(bundleIdentifier: whatsapp.bundleIdentifier, pid: 101, displayName: "WhatsApp")
        _ = engine.handle(.appActivated(relaunched), at: t0)
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .authenticating(requestID: id(2)))
    }

    func testNewProcessWithSameBundleIDStartsLocked() {
        var engine = makeEngine(relockOnSwitch: false)
        unlock(&engine, whatsapp, at: t0)
        let other = AppRef(bundleIdentifier: whatsapp.bundleIdentifier, pid: 555, displayName: "WhatsApp")
        let commands = engine.handle(.appActivated(other), at: t0)
        XCTAssertTrue(commands.contains(.hideApp(other)))
    }

    // T-ENG-11
    func testEmergencyRecoveryCollapsesWithoutUnlocking() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        let commands = engine.handle(.emergencyRecoveryRequested, at: t0)
        XCTAssertEqual(commands, [
            .record(.init(.emergencyRecoveryUsed, whatsapp.bundleIdentifier)),
            .cancelAuthentication(requestID: id(1)),
            .hideApp(whatsapp),
            .dismissCurtain,
            .cancelTimer(.cardTimeout),
        ])
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .locked)
        XCTAssertFalse(commands.contains { if case .unhideAndActivate = $0 { return true }; return false })
    }

    // T-ENG-12
    func testCardTimeoutBehavesLikeEmergencyRecovery() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        let commands = engine.handle(.timerFired(.cardTimeout), at: t0.addingTimeInterval(60))
        XCTAssertTrue(commands.contains(.dismissCurtain))
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .locked)
    }

    // T-ENG-13
    func testNonLockableAppsAreIgnored() {
        var engine = makeEngine()
        let commands = engine.handle(.configurationChanged([
            AppPolicy(bundleIdentifier: "com.apple.Terminal", displayName: "Terminal", appearance: .maximum, relockOnSwitch: true),
        ]), at: t0)
        XCTAssertEqual(commands, [.record(.init(.nonLockableIgnored, "com.apple.Terminal"))])
        let terminal = AppRef(bundleIdentifier: "com.apple.Terminal", pid: 9, displayName: "Terminal")
        XCTAssertEqual(engine.handle(.appActivated(terminal), at: t0), [])
    }

    // T-ENG-14
    func testPrivilegedActionWithoutFreshAuthRequestsAuthentication() {
        var engine = makeEngine()
        let commands = engine.handle(.privilegedActionRequested(.quit), at: t0)
        XCTAssertEqual(commands, [.requestAuthentication(requestID: id(1), purpose: .privileged(.quit), reason: "quit CahVeil")])
        let done = engine.handle(.authCompleted(requestID: id(1), outcome: .success), at: t0)
        XCTAssertEqual(done.last, .performPrivilegedAction(.quit))
    }

    func testDeniedPrivilegedActionDoesNotPerform() {
        var engine = makeEngine()
        _ = engine.handle(.privilegedActionRequested(.delist(bundleIdentifier: whatsapp.bundleIdentifier)), at: t0)
        let commands = engine.handle(.authCompleted(requestID: id(1), outcome: .failed), at: t0)
        XCTAssertFalse(commands.contains { if case .performPrivilegedAction = $0 { return true }; return false })
    }

    // Reset erases everything, so a recent unlock is never enough: always ask again.
    func testResetAlwaysNeedsFreshAuthentication() {
        var engine = makeEngine()
        unlock(&engine, whatsapp, at: t0)
        let commands = engine.handle(.privilegedActionRequested(.reset), at: t0.addingTimeInterval(5))
        XCTAssertFalse(commands.contains { if case .performPrivilegedAction = $0 { return true }; return false })
        XCTAssertTrue(commands.contains { if case .requestAuthentication(_, .privileged(.reset), _) = $0 { return true }; return false })
    }

    // Quit and Restart to update switch protection off for a moment or for good, so they
    // ask every time: after a cancel, and straight after an unlock.
    func testQuitAndRestartToUpdateAskEveryTime() {
        for action in [PrivilegedAction.quit, .installUpdate] {
            var engine = makeEngine()
            unlock(&engine, whatsapp, at: t0)
            for second in [5.0, 8.0] {
                let now = t0.addingTimeInterval(second)
                let asked = engine.handle(.privilegedActionRequested(action), at: now)
                XCTAssertFalse(asked.contains(.performPrivilegedAction(action)))
                XCTAssertEqual(requestIDs(asked).count, 1)
                let cancelled = engine.handle(.authCompleted(requestID: requestIDs(asked)[0], outcome: .cancelled), at: now)
                XCTAssertFalse(cancelled.contains(.performPrivilegedAction(action)))
            }
        }
    }

    // T-ENG-15
    func testRecentTrustedAuthIsReusedWithinThirtySeconds() {
        var engine = makeEngine()
        unlock(&engine, whatsapp, at: t0)
        let commands = engine.handle(.privilegedActionRequested(.editSettings), at: t0.addingTimeInterval(20))
        XCTAssertEqual(commands.last, .performPrivilegedAction(.editSettings))
        let later = engine.handle(.privilegedActionRequested(.editSettings), at: t0.addingTimeInterval(31))
        XCTAssertEqual(requestIDs(later).count, 1)
    }

    // T-ENG-17 and pause semantics (F-04.4)
    func testPauseIsTimeBoxedAndResumeRelocksEverything() {
        var engine = makeEngine()
        unlock(&engine, whatsapp, at: t0)
        let pause = engine.handle(.privilegedActionRequested(.pause(.minutes(15))), at: t0)
        XCTAssertTrue(pause.contains(.persistMode(.paused(until: t0.addingTimeInterval(900)))))
        XCTAssertTrue(pause.contains(.scheduleTimer(.pauseEnd, at: t0.addingTimeInterval(900))))

        // While paused, activations are not locked.
        XCTAssertEqual(engine.handle(.appActivated(notes), at: t0.addingTimeInterval(10)), [])

        // Early timer does nothing; the real one resumes and re-locks tracked apps.
        XCTAssertEqual(engine.handle(.timerFired(.pauseEnd), at: t0.addingTimeInterval(10)), [])
        let resume = engine.handle(.timerFired(.pauseEnd), at: t0.addingTimeInterval(900))
        XCTAssertTrue(resume.contains(.hideApp(whatsapp)))
        XCTAssertTrue(resume.contains(.hideApp(notes)))
        XCTAssertEqual(engine.state.mode, .active)
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .locked)
    }

    // F-09.4 (0.1 subset): relock on switch-away hides the app.
    func testRelockOnSwitchAway() {
        var engine = makeEngine()
        unlock(&engine, whatsapp, at: t0)
        let commands = engine.handle(.appDeactivated(whatsapp), at: t0)
        XCTAssertEqual(commands, [.hideApp(whatsapp), .record(.init(.relockOnSwitch, whatsapp.bundleIdentifier))])
    }

    func testNoRelockWhenRuleIsOff() {
        var engine = makeEngine(relockOnSwitch: false)
        unlock(&engine, whatsapp, at: t0)
        XCTAssertEqual(engine.handle(.appDeactivated(whatsapp), at: t0), [])
        XCTAssertEqual(engine.handle(.appActivated(whatsapp), at: t0), [])
    }

    func testFailedAuthKeepsCurtainAndCountsFailures() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        let first = engine.handle(.authCompleted(requestID: id(1), outcome: .failed), at: t0)
        XCTAssertTrue(first.contains(.updateCard(.failed(attempts: 1))))
        let retry = engine.handle(.unlockRequested(bundleIdentifier: whatsapp.bundleIdentifier), at: t0)
        XCTAssertEqual(requestIDs(retry), [id(2)])
        let second = engine.handle(.authCompleted(requestID: id(2), outcome: .failed), at: t0)
        XCTAssertTrue(second.contains(.updateCard(.failed(attempts: 2))))
        XCTAssertEqual(engine.state.curtainApp, whatsapp.bundleIdentifier)
        XCTAssertFalse((first + second).contains(.dismissCurtain))
    }

    func testCancelledAuthDoesNotCountAsFailure() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        _ = engine.handle(.authCompleted(requestID: id(1), outcome: .cancelled), at: t0)
        XCTAssertEqual(engine.state.apps[whatsapp.bundleIdentifier]?.consecutiveFailures, 0)
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .locked)
    }

    func testActivatingSecondProtectedAppMovesCurtain() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        let commands = engine.handle(.appActivated(notes), at: t0)
        XCTAssertTrue(commands.contains(.cancelAuthentication(requestID: id(1))))
        XCTAssertTrue(commands.contains(.presentCurtain(notes, appearance: .maximum)))
        XCTAssertEqual(engine.state.curtainApp, notes.bundleIdentifier)
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .locked)
    }

    func testDelistedAppIsForgotten() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        _ = engine.handle(.configurationChanged([
            AppPolicy(bundleIdentifier: notes.bundleIdentifier, displayName: "Notes", appearance: .maximum, relockOnSwitch: true),
        ]), at: t0)
        XCTAssertNil(engine.lockState(of: whatsapp.bundleIdentifier))
        XCTAssertNil(engine.state.curtainApp)
        XCTAssertEqual(engine.handle(.appActivated(whatsapp), at: t0), [])
    }

    // F-10.2: without authentication, "do not open at login" would switch protection off at the next restart.
    func testTurningOffLaunchAtLoginNeedsAuthentication() {
        var engine = makeEngine()
        let asked = engine.handle(.privilegedActionRequested(.disableLaunchAtLogin), at: t0)
        XCTAssertEqual(requestIDs(asked), [id(1)])
        XCTAssertFalse(asked.contains(.performPrivilegedAction(.disableLaunchAtLogin)))
        let cancelled = engine.handle(.authCompleted(requestID: id(1), outcome: .cancelled), at: t0)
        XCTAssertFalse(cancelled.contains(.performPrivilegedAction(.disableLaunchAtLogin)))

        _ = engine.handle(.privilegedActionRequested(.disableLaunchAtLogin), at: t0)
        let done = engine.handle(.authCompleted(requestID: id(2), outcome: .success), at: t0)
        XCTAssertTrue(done.contains(.performPrivilegedAction(.disableLaunchAtLogin)))
        XCTAssertTrue(done.contains(.record(.init(.loginItemDisabled, nil, ["reason": "settings"]))))

        // The approval above is 5 s old; it must not cover a second one.
        let again = engine.handle(.privilegedActionRequested(.disableLaunchAtLogin), at: t0.addingTimeInterval(5))
        XCTAssertEqual(requestIDs(again), [id(3)])
        XCTAssertFalse(again.contains(.performPrivilegedAction(.disableLaunchAtLogin)))
    }

    // MARK: - Relock when the Mac is left (F-09.1 to F-09.3)

    private func makeIdleEngine(whatsappIdle: TimeInterval?, notesIdle: TimeInterval?) -> SecurityPolicyEngine {
        var engine = makeEngine(relockOnSwitch: false)
        _ = engine.handle(.configurationChanged([
            AppPolicy(bundleIdentifier: whatsapp.bundleIdentifier, displayName: "WhatsApp", appearance: .minimal, relockOnSwitch: false, idleTimeout: whatsappIdle),
            AppPolicy(bundleIdentifier: notes.bundleIdentifier, displayName: "Notes", appearance: .maximum, relockOnSwitch: false, idleTimeout: notesIdle),
        ]), at: t0)
        return engine
    }

    // T-ENG-18
    func testEveryMacLockTriggerLocksAllUnlockedApps() {
        let expected: [MacLockTrigger: SecurityEventType] = [
            .sleep: .relockOnSleep, .screenLock: .relockOnScreenLock,
            .screenSaver: .relockOnScreenLock, .userSwitch: .relockOnScreenLock,
        ]
        for trigger in MacLockTrigger.allCases {
            var engine = makeEngine(relockOnSwitch: false)
            unlock(&engine, whatsapp, at: t0)
            unlock(&engine, notes, at: t0)
            let commands = engine.handle(.macLocked(trigger), at: t0.addingTimeInterval(5))
            XCTAssertEqual(commands, [
                .endSettingsSession,
                .hideApp(notes), .record(.init(expected[trigger]!, notes.bundleIdentifier, ["reason": trigger.rawValue])),
                .hideApp(whatsapp), .record(.init(expected[trigger]!, whatsapp.bundleIdentifier, ["reason": trigger.rawValue])),
            ], "\(trigger)")
            XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .locked)
            XCTAssertEqual(engine.lockState(of: notes.bundleIdentifier), .locked)
        }
    }

    // T-ENG-19: a Touch ID that succeeds after the Mac went to sleep unlocks nothing.
    func testMacLockCancelsPendingUnlockAndLateSuccessIsIgnored() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        let commands = engine.handle(.macLocked(.sleep), at: t0)
        XCTAssertEqual(commands.first, .record(.init(.lockAbandoned, whatsapp.bundleIdentifier, ["reason": "sleep"])))
        XCTAssertTrue(commands.contains(.cancelAuthentication(requestID: id(1))))
        XCTAssertTrue(commands.contains(.dismissCurtain))
        XCTAssertEqual(engine.handle(.authCompleted(requestID: id(1), outcome: .success), at: t0.addingTimeInterval(1)), [])
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .locked)
    }

    func testMacLockCancelsPrivilegedPromptAndForgetsRecentAuth() {
        var engine = makeEngine()
        _ = engine.handle(.privilegedActionRequested(.quit), at: t0)
        let commands = engine.handle(.macLocked(.screenLock), at: t0)
        XCTAssertTrue(commands.contains(.cancelAuthentication(requestID: id(1))))
        XCTAssertEqual(engine.handle(.authCompleted(requestID: id(1), outcome: .success), at: t0), [])

        // An unlock 5 s ago would normally open Settings (T-ENG-15); not across a screen lock.
        unlock(&engine, whatsapp, at: t0.addingTimeInterval(10))
        _ = engine.handle(.macLocked(.screenLock), at: t0.addingTimeInterval(12))
        let edit = engine.handle(.privilegedActionRequested(.editSettings), at: t0.addingTimeInterval(15))
        XCTAssertEqual(requestIDs(edit).count, 1)
    }

    func testMacLockWhilePausedKeepsThePause() {
        var engine = makeEngine()
        _ = engine.handle(.privilegedActionRequested(.pause(.minutes(15))), at: t0)
        _ = engine.handle(.authCompleted(requestID: id(1), outcome: .success), at: t0)
        XCTAssertEqual(engine.handle(.macLocked(.sleep), at: t0.addingTimeInterval(5)), [.endSettingsSession])
        XCTAssertEqual(engine.state.mode, .paused(until: t0.addingTimeInterval(900)))
    }

    /// Hiding the front app makes macOS activate the next one. If that app was locked in
    /// the same step, nobody is there to answer a Touch ID prompt for it.
    func testActivationCausedByUnattendedLockShowsNoCard() {
        var engine = makeEngine(relockOnSwitch: false)
        unlock(&engine, whatsapp, at: t0)
        unlock(&engine, notes, at: t0)
        let lockedAt = t0.addingTimeInterval(60)
        _ = engine.handle(.macLocked(.sleep), at: lockedAt)
        XCTAssertEqual(engine.handle(.appActivated(notes), at: lockedAt.addingTimeInterval(0.1)), [
            .hideApp(notes), .record(.init(.lockReasserted, notes.bundleIdentifier, ["reason": "unattended"])),
        ])
        XCTAssertNil(engine.state.curtainApp)
        // From 0.5 s (the runtime's "still visible" check, or the user coming back) the card shows.
        XCTAssertEqual(requestIDs(engine.handle(.appActivated(notes), at: lockedAt.addingTimeInterval(0.5))).count, 1)
        XCTAssertEqual(engine.state.curtainApp, notes.bundleIdentifier)
    }

    // T-ENG-20
    func testIdleTimeoutIsPerApp() {
        var engine = makeIdleEngine(whatsappIdle: 60, notesIdle: 300)
        unlock(&engine, whatsapp, at: t0)
        unlock(&engine, notes, at: t0)
        XCTAssertEqual(engine.handle(.idleReached(seconds: 59), at: t0.addingTimeInterval(59)), [])
        XCTAssertEqual(engine.handle(.idleReached(seconds: 60), at: t0.addingTimeInterval(60)), [
            .endSettingsSession,
            .hideApp(whatsapp), .record(.init(.relockOnIdle, whatsapp.bundleIdentifier, ["reason": "idle"])),
        ])
        XCTAssertEqual(engine.lockState(of: notes.bundleIdentifier), .unlocked(at: t0))
        _ = engine.handle(.idleReached(seconds: 300), at: t0.addingTimeInterval(300))
        XCTAssertEqual(engine.lockState(of: notes.bundleIdentifier), .locked)
    }

    func testIdleNeverMeansNever() {
        var engine = makeIdleEngine(whatsappIdle: nil, notesIdle: nil)
        unlock(&engine, whatsapp, at: t0)
        XCTAssertEqual(engine.handle(.idleReached(seconds: 86_400), at: t0.addingTimeInterval(86_400)), [])
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .unlocked(at: t0))
    }

    /// Unlocking by Touch ID alone does not reset the system's idle time. The app must
    /// not lock again at the next 5-second poll.
    func testUnlockCountsAsActivityForIdle() {
        var engine = makeIdleEngine(whatsappIdle: 60, notesIdle: 60)
        unlock(&engine, whatsapp, at: t0)
        _ = engine.handle(.idleReached(seconds: 600), at: t0.addingTimeInterval(5))
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .unlocked(at: t0))
        _ = engine.handle(.idleReached(seconds: 655), at: t0.addingTimeInterval(60))
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .locked)
    }

    // MARK: - Lock-card records (every lock-state change is logged)

    func testCurtainMovingToAnotherAppRecordsWhyTheFirstLockEnded() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        let commands = engine.handle(.appActivated(notes), at: t0)
        XCTAssertEqual(Array(commands.prefix(2)), [
            .record(.init(.lockAbandoned, whatsapp.bundleIdentifier, ["reason": "otherAppSelected"])),
            .cancelAuthentication(requestID: id(1)),
        ])
    }

    func testActivatingUnlockedAppWhileAnotherIsCurtainedRecordsAbandon() {
        var engine = makeEngine(relockOnSwitch: false)
        unlock(&engine, notes, at: t0)
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        let commands = engine.handle(.appActivated(notes), at: t0)
        XCTAssertTrue(commands.contains(.record(.init(.lockAbandoned, whatsapp.bundleIdentifier, ["reason": "otherAppSelected"]))))
        XCTAssertTrue(commands.contains(.hideApp(whatsapp)))
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .locked)
        XCTAssertNil(engine.state.curtainApp)
    }

    func testUnlockRetryFromCardIsRecorded() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        _ = engine.handle(.authCompleted(requestID: id(1), outcome: .failed), at: t0)
        let retry = engine.handle(.unlockRequested(bundleIdentifier: whatsapp.bundleIdentifier), at: t0)
        XCTAssertEqual(retry.first, .record(.init(.lockReasserted, whatsapp.bundleIdentifier, ["reason": "unlockRetry"])))
        XCTAssertEqual(requestIDs(retry), [id(2)])
    }

    func testQuittingTheCurtainedAppRecordsAbandon() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        let commands = engine.handle(.appTerminated(bundleIdentifier: whatsapp.bundleIdentifier), at: t0)
        XCTAssertEqual(commands.first, .record(.init(.lockAbandoned, whatsapp.bundleIdentifier, ["reason": "appQuit"])))
        XCTAssertTrue(commands.contains(.cancelAuthentication(requestID: id(1))))
        XCTAssertNil(engine.state.curtainApp)
    }

    func testDelistingTheCurtainedAppRecordsAbandon() {
        var engine = makeEngine()
        _ = engine.handle(.appActivated(whatsapp), at: t0)
        let commands = engine.handle(.configurationChanged([
            AppPolicy(bundleIdentifier: notes.bundleIdentifier, displayName: "Notes", appearance: .maximum, relockOnSwitch: true),
        ]), at: t0)
        XCTAssertEqual(commands.first, .record(.init(.lockAbandoned, whatsapp.bundleIdentifier, ["reason": "delisted"])))
        XCTAssertNil(engine.state.curtainApp)
    }

    /// Found by the invariant run: while paused, a startup scan listing two WhatsApp
    /// processes reset an unlocked one to locked with nothing in the log.
    func testPausedScanAndLaunchStillRecordWithoutHiding() {
        var engine = makeEngine()
        unlock(&engine, whatsapp, at: t0)
        _ = engine.handle(.privilegedActionRequested(.pause(.untilNextLogin)), at: t0)
        let second = AppRef(bundleIdentifier: whatsapp.bundleIdentifier, pid: 101, displayName: "WhatsApp")
        let scan = engine.handle(.startupScan([whatsapp, second]), at: t0)
        XCTAssertEqual(scan, [.record(.init(.startupScanLocked, whatsapp.bundleIdentifier, ["reason": "paused"]))])
        XCTAssertEqual(engine.lockState(of: whatsapp.bundleIdentifier), .locked)
        let launch = engine.handle(.appLaunched(notes), at: t0)
        XCTAssertEqual(launch, [.record(.init(.appLaunchedProtected, notes.bundleIdentifier, ["reason": "paused"]))])
    }

    // MARK: - Invariants (T-ENG-INV) and determinism (T-ENG-DET)

    /// TEST-PLAN §4.1: 10 000 seeded random sequences, invariants checked after every step.
    func testInvariantsHoldForRandomEventSequences() {
        var rng = SeededGenerator(seed: 0xC4A5)
        var failures = 0
        for sequence in 0..<10_000 {
            var engine = makeEngine(relockOnSwitch: Bool.random(using: &rng))
            var issuedRequests: [UUID] = []
            var now = t0
            for step in 0..<40 {
                now = now.addingTimeInterval(Double(Int.random(in: 0...90, using: &rng)))
                let event = randomEvent(&rng, issuedRequests)
                let before = engine.state
                let commands = engine.handle(event, at: now)
                issuedRequests += requestIDs(commands)
                for problem in invariantViolations(before: before, after: engine.state, event: event, commands: commands) {
                    XCTFail("sequence \(sequence) step \(step): \(problem)")
                    failures += 1
                }
                if failures >= 20 { return } // enough to diagnose; keep the log readable
            }
        }
    }

    /// The checker itself must catch a broken engine, or a green run proves nothing.
    func testInvariantCheckerCatchesViolations() {
        var before = PolicyState()
        before.apps[whatsapp.bundleIdentifier] = AppRuntime(ref: whatsapp, lock: .locked)
        var after = before
        after.apps[whatsapp.bundleIdentifier]?.lock = .unlocked(at: t0)
        // Unlocked by a timer, with no record and an unhide: I-2, I-3 and the record rule all fire.
        let problems = invariantViolations(before: before, after: after, event: .timerFired(.cardTimeout),
                                           commands: [.unhideAndActivate(whatsapp)])
        XCTAssertTrue(problems.contains { $0.hasPrefix("I-2") })
        XCTAssertTrue(problems.contains { $0.hasPrefix("I-3") })
        XCTAssertTrue(problems.contains { $0.hasPrefix("I-4") })
        XCTAssertTrue(problems.contains { $0.hasPrefix("REC") })

        // A protected, locked app activated without a hide: I-1.
        before.policies[whatsapp.bundleIdentifier] = AppPolicy(bundleIdentifier: whatsapp.bundleIdentifier, displayName: "WhatsApp", appearance: .minimal, relockOnSwitch: true)
        XCTAssertTrue(invariantViolations(before: before, after: before, event: .appActivated(whatsapp), commands: [])
            .contains { $0.hasPrefix("I-1") })

        // Degraded cleared by anything but a drawn card, and without a record.
        var degraded = before
        degraded.degraded = .shieldUnavailable
        let cleared = invariantViolations(before: degraded, after: before, event: .timerFired(.cardTimeout), commands: [])
        XCTAssertTrue(cleared.contains { $0.hasPrefix("DEGRADED") })
        XCTAssertTrue(cleared.contains { $0.hasPrefix("REC degraded") })

        // An app still unlocked after the Mac locked: I-5.
        XCTAssertTrue(invariantViolations(before: after, after: after, event: .macLocked(.sleep), commands: [])
            .contains { $0.hasPrefix("I-5") })

        // An unprotected app's activation that changes anything: I-6.
        var moved = before
        moved.curtainApp = nil
        before.curtainApp = whatsapp.bundleIdentifier
        XCTAssertTrue(invariantViolations(before: before, after: moved, event: .appActivated(safari), commands: [])
            .contains { $0.hasPrefix("I-6") })
    }

    func testReplayIsDeterministic() {
        func run() -> [[PolicyCommand]] {
            var rng = SeededGenerator(seed: 42)
            var engine = makeEngine()
            var issued: [UUID] = []
            return (0..<200).map { step in
                let commands = engine.handle(randomEvent(&rng, issued), at: t0.addingTimeInterval(Double(step * 7)))
                issued += requestIDs(commands)
                return commands
            }
        }
        XCTAssertEqual(run(), run())
    }

    /// T-ENG-DET: a recorded session (the kind `CVL_TRACE_FILE` captures) replayed on two
    /// fresh engines gives byte-identical command streams.
    func testRecordedSessionReplaysByteForByte() {
        let log: [(TimeInterval, PolicyEvent)] = [
            (0, .startupScan([whatsapp, safari])),
            (1, .appLaunched(notes)),
            (2, .appActivated(whatsapp)),
            (3, .appActivated(authAgent)),
            (4, .authCompleted(requestID: id(1), outcome: .failed)),
            (5, .unlockRequested(bundleIdentifier: whatsapp.bundleIdentifier)),
            (6, .authCompleted(requestID: id(2), outcome: .success)),
            (7, .appActivated(notes)),
            (8, .appActivated(safari)),
            (9, .lockCardDismissed),
            (10, .appDeactivated(whatsapp)),
            (11, .privilegedActionRequested(.pause(.minutes(15)))),
            (911, .timerFired(.pauseEnd)),
            (912, .appWindowsClosed(bundleIdentifier: whatsapp.bundleIdentifier)),
            (913, .appActivated(notes)),
            (914, .emergencyRecoveryRequested),
            (915, .appTerminated(bundleIdentifier: notes.bundleIdentifier)),
            (916, .privilegedActionRequested(.quit)),
            (917, .authCompleted(requestID: id(5), outcome: .success)),
        ]
        func replay() -> (text: String, commands: [PolicyCommand]) {
            var engine = makeEngine()
            var all: [PolicyCommand] = []
            let text = log.map { offset, event in
                let commands = engine.handle(event, at: t0.addingTimeInterval(offset))
                all += commands
                return "\(event) -> " + commands.map(canonical).joined(separator: "; ")
            }.joined(separator: "\n")
            return (text, all)
        }
        let first = replay()
        XCTAssertEqual(Data(first.text.utf8), Data(replay().text.utf8))
        // The session really exercised the lock path, not a run of no-ops.
        XCTAssertTrue(first.commands.contains(.unhideAndActivate(whatsapp)))
        XCTAssertTrue(first.commands.contains(.record(.init(.lockReasserted, whatsapp.bundleIdentifier, ["reason": "unlockRetry"]))))
        XCTAssertEqual(first.commands.last, .performPrivilegedAction(.quit))
    }

    /// Text form of a command with record details in key order, so the byte comparison
    /// does not depend on dictionary iteration order.
    private func canonical(_ command: PolicyCommand) -> String {
        guard case .record(let r) = command else { return "\(command)" }
        let details = r.details.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        return "record(\(r.type.rawValue) \(r.bundleIdentifier ?? "-") [\(details)])"
    }

    private func randomEvent(_ rng: inout SeededGenerator, _ requests: [UUID]) -> PolicyEvent {
        // A second WhatsApp process covers relaunch with a new pid.
        let relaunched = AppRef(bundleIdentifier: whatsapp.bundleIdentifier, pid: 101, displayName: "WhatsApp")
        let apps = [whatsapp, relaunched, notes, safari, authAgent]
        let app = apps.randomElement(using: &rng)!
        let request = requests.randomElement(using: &rng) ?? UUID()
        let outcomes: [AuthOutcome] = [.success, .failed, .cancelled]
        let actions: [PrivilegedAction] = [.quit, .installUpdate, .pause(.minutes(15)), .pause(.untilNextLogin), .resume, .editSettings,
                                           .delist(bundleIdentifier: notes.bundleIdentifier), .disableLaunchAtLogin]
        switch Int.random(in: 0..<19, using: &rng) {
        case 0: return .appLaunched(app)
        case 1, 2: return .appActivated(app)
        case 3: return .appDeactivated(app)
        case 4: return .appTerminated(bundleIdentifier: app.bundleIdentifier)
        case 5: return .authCompleted(requestID: request, outcome: outcomes.randomElement(using: &rng)!)
        case 6: return .emergencyRecoveryRequested
        case 7: return .lockCardDismissed
        case 8: return .unlockRequested(bundleIdentifier: app.bundleIdentifier)
        case 9: return .privilegedActionRequested(actions.randomElement(using: &rng)!)
        case 10: return .timerFired([TimerID.cardTimeout, .pauseEnd].randomElement(using: &rng)!)
        case 11: return .startupScan(apps.filter { _ in Bool.random(using: &rng) })
        case 12: return .shieldFailed(bundleIdentifier: app.bundleIdentifier)
        case 13:
            let all = [
                AppPolicy(bundleIdentifier: whatsapp.bundleIdentifier, displayName: "WhatsApp", appearance: .minimal, relockOnSwitch: Bool.random(using: &rng), idleTimeout: 60),
                AppPolicy(bundleIdentifier: notes.bundleIdentifier, displayName: "Notes", appearance: .maximum, relockOnSwitch: Bool.random(using: &rng), idleTimeout: 300),
                AppPolicy(bundleIdentifier: "com.apple.Terminal", displayName: "Terminal", appearance: .maximum, relockOnSwitch: true),
            ]
            return .configurationChanged(all.filter { _ in Int.random(in: 0..<4, using: &rng) > 0 })
        case 14: return .macLocked(MacLockTrigger.allCases.randomElement(using: &rng)!)
        case 15: return .idleReached(seconds: Double(Int.random(in: 0...400, using: &rng)))
        case 16: return .shieldPresented(bundleIdentifier: app.bundleIdentifier)
        default: return .appWindowsClosed(bundleIdentifier: app.bundleIdentifier)
        }
    }

    private func isUnlocked(_ app: AppRuntime?) -> Bool {
        if case .unlocked = app?.lock { return true }
        return false
    }

    /// Checks SECURITY-STATES §1 invariants I-1 to I-6 plus the TEST-PLAN §4.1
    /// extras. Quick Lock joins I-5 when it exists (0.3).
    /// Returns one line per violation, each prefixed with its rule.
    private func invariantViolations(before: PolicyState, after: PolicyState, event: PolicyEvent,
                                     commands: [PolicyCommand]) -> [String] {
        var problems: [String] = []
        let paused: Bool = { if case .paused = after.mode { return true }; return false }()

        // No unhide is ever emitted for an app that is not Unlocked afterwards.
        for case .unhideAndActivate(let ref) in commands where !isUnlocked(after.apps[ref.bundleIdentifier]) {
            problems.append("UNHIDE \(ref.bundleIdentifier) not unlocked after \(event)")
        }

        // I-1: every activation of a Locked or Authenticating protected app re-issues hideApp.
        if case .appActivated(let ref) = event, !paused, after.policies[ref.bundleIdentifier] != nil,
           let app = after.apps[ref.bundleIdentifier], !isUnlocked(app), !commands.contains(.hideApp(ref)) {
            problems.append("I-1 \(ref.bundleIdentifier) \(app.lock) activated without hideApp")
        }

        for (id, app) in after.apps {
            let previous = before.apps[id]
            let samePid = previous?.ref.pid == app.ref.pid
            // I-2: Unlocked is reachable only through a successful authentication of its own request.
            if isUnlocked(app), !(samePid && isUnlocked(previous)) {
                var viaOwnRequest = false
                if case .authCompleted(let rid, .success) = event, samePid,
                   previous?.lock == .authenticating(requestID: rid) { viaOwnRequest = true }
                if !viaOwnRequest { problems.append("I-2 \(id) unlocked by \(event)") }
            }
            // I-3: time passing alone never moves an app out of Locked.
            if case .timerFired = event, samePid, previous?.lock == .locked, app.lock != .locked {
                problems.append("I-3 \(id) left Locked on \(event)")
            }
            // Every lock-state change is recorded, naming the app or as a global event.
            if samePid, let previous, previous.lock != app.lock,
               !commands.contains(where: { if case .record(let r) = $0 { return r.bundleIdentifier == id || r.bundleIdentifier == nil }; return false }) {
                problems.append("REC \(id) \(previous.lock) -> \(app.lock) unrecorded on \(event)")
            }
        }

        // I-4: emergency recovery, card dismissal, card timeout and cancel never unlock.
        let neverUnlocks: Bool = {
            switch event {
            case .emergencyRecoveryRequested, .lockCardDismissed, .timerFired: return true
            case .authCompleted(_, let outcome): return outcome != .success
            default: return false
            }
        }()
        if neverUnlocks, commands.contains(where: { if case .unhideAndActivate = $0 { return true }; return false }) {
            problems.append("I-4 unhide on \(event)")
        }
        switch event {
        case .emergencyRecoveryRequested, .lockCardDismissed, .timerFired(.cardTimeout):
            if after.curtainApp != nil { problems.append("I-4 curtain still up after \(event)") }
        default: break
        }

        // The curtain always belongs to a tracked, not-unlocked app; losing it is recorded.
        if let curtain = after.curtainApp, after.apps[curtain] == nil || isUnlocked(after.apps[curtain]) {
            problems.append("CURTAIN over \(curtain) in wrong state after \(event)")
        }
        if let old = before.curtainApp, old != after.curtainApp,
           !commands.contains(where: { if case .record(let r) = $0 { return r.bundleIdentifier == old || r.bundleIdentifier == nil }; return false }) {
            problems.append("REC curtain left \(old) unrecorded on \(event)")
        }
        if before.mode != after.mode,
           !commands.contains(where: { if case .record(let r) = $0 { return r.type == .protectionPaused || r.type == .protectionResumed }; return false }) {
            problems.append("REC mode change unrecorded on \(event)")
        }
        if before.degraded != after.degraded {
            let type: SecurityEventType = after.degraded == nil ? .degradedCleared : .degradedEntered
            if !commands.contains(where: { if case .record(let r) = $0 { return r.type == type }; return false }) {
                problems.append("REC degraded change unrecorded on \(event)")
            }
            if after.degraded == nil {
                if case .shieldPresented = event {} else { problems.append("DEGRADED cleared by \(event)") }
            }
        }

        // I-5: once the Mac locks, no app stays unlocked and no prompt stays pending.
        if case .macLocked = event {
            if !paused { for (id, app) in after.apps where app.lock != .locked { problems.append("I-5 \(id) \(app.lock) after \(event)") } }
            if after.curtainApp != nil || !after.pendingPrivileged.isEmpty { problems.append("I-5 prompt pending after \(event)") }
        }

        // I-6: activating an app CahVeil does not protect (including the Touch ID host) changes nothing.
        if case .appActivated(let ref) = event, before.policies[ref.bundleIdentifier] == nil {
            if !commands.isEmpty { problems.append("I-6 commands for unprotected \(ref.bundleIdentifier)") }
            if before != after { problems.append("I-6 state changed by unprotected \(ref.bundleIdentifier)") }
        }
        return problems
    }
}

/// Small deterministic PRNG (SplitMix64) for reproducible property tests.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
