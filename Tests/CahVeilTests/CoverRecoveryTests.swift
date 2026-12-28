import XCTest
@testable import CahVeil

/// F-01.2 / F-01.9: the fallback cover keeps failing closed while the app shows
/// itself, and comes off once the app has stayed hidden (CoverRecovery).
final class CoverRecoveryTests: XCTestCase {
    private func hiddenTick(_ r: inout CoverRecovery, fallback: Bool = true, coverUp: Bool = true) -> CoverRecovery.Action {
        r.tick(appHidden: true, appHasWindowsOnScreen: false, coverUp: coverUp, coverIsFallback: fallback)
    }

    func testFallbackCoverComesOffAfterAppStaysHidden() {
        var r = CoverRecovery()
        for _ in 1..<CoverRecovery.settleTicks { XCTAssertEqual(hiddenTick(&r), .none) }
        XCTAssertEqual(hiddenTick(&r), .removeFallbackCover)
    }

    func testAppShowingItselfResetsTheCountAndCoversAgain() {
        var r = CoverRecovery()
        _ = hiddenTick(&r)
        _ = hiddenTick(&r)
        XCTAssertEqual(r.tick(appHidden: false, appHasWindowsOnScreen: true, coverUp: true, coverIsFallback: true), .rehideAndCover)
        for _ in 1..<CoverRecovery.settleTicks { XCTAssertEqual(hiddenTick(&r), .none) }
        XCTAssertEqual(hiddenTick(&r), .removeFallbackCover)
    }

    func testWindowOnScreenCountsAsVisibleEvenIfMarkedHidden() {
        var r = CoverRecovery()
        XCTAssertEqual(r.tick(appHidden: true, appHasWindowsOnScreen: true, coverUp: false, coverIsFallback: false), .rehideAndCover)
    }

    func testVisibleAppWithCardOnlyIsCovered() {
        var r = CoverRecovery()
        XCTAssertEqual(r.tick(appHidden: false, appHasWindowsOnScreen: false, coverUp: false, coverIsFallback: false), .rehideAndCover)
    }

    func testBlackoutChosenByTheUserIsNeverRemoved() {
        var r = CoverRecovery()
        for _ in 0..<(CoverRecovery.settleTicks * 3) { XCTAssertEqual(hiddenTick(&r, fallback: false), .none) }
    }

    func testCardOnlyWithHiddenAppDoesNothing() {
        var r = CoverRecovery()
        for _ in 0..<(CoverRecovery.settleTicks * 3) { XCTAssertEqual(hiddenTick(&r, fallback: false, coverUp: false), .none) }
    }

    // T-CVR-01: a hide still in progress is not a refusal, so no cover goes up for it.
    func testHideInProgressIsNotCovered() {
        var r = CoverRecovery()
        XCTAssertEqual(r.tick(appHidden: false, appHasWindowsOnScreen: true, coverUp: false, coverIsFallback: false, hideInProgress: true), .none)
        XCTAssertEqual(r.tick(appHidden: false, appHasWindowsOnScreen: true, coverUp: false, coverIsFallback: false, hideInProgress: false), .rehideAndCover)
    }

    // T-CVR-01: a cover that is already up is never affected by the wait.
    func testHideInProgressKeepsAnExistingCover() {
        var r = CoverRecovery()
        for _ in 1..<CoverRecovery.settleTicks { _ = hiddenTick(&r) }
        XCTAssertEqual(r.tick(appHidden: false, appHasWindowsOnScreen: true, coverUp: true, coverIsFallback: true, hideInProgress: true), .rehideAndCover)
        XCTAssertEqual(hiddenTick(&r), .none) // the count started again
    }
}
