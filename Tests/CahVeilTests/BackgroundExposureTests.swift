import XCTest
@testable import CahVeil

/// F-01.10: a locked app left on screen in the background (full screen on a second
/// display) is covered, and the cover comes off only once the app has really gone.
final class BackgroundExposureTests: XCTestCase {
    private let id = "com.apple.TextEdit"

    func testLockedAppStillOnScreenIsCovered() {
        var exposure = BackgroundExposure()
        XCTAssertEqual(exposure.tick(id, locked: true, isCurtainApp: false, onScreen: true, coverUp: false), .rehideAndCover)
        // Still showing next second: keep re-hiding (the runtime keeps the cover up).
        XCTAssertEqual(exposure.tick(id, locked: true, isCurtainApp: false, onScreen: true, coverUp: true), .rehideAndCover)
    }

    func testHiddenLockedAppNeedsNoCover() {
        var exposure = BackgroundExposure()
        XCTAssertEqual(exposure.tick(id, locked: true, isCurtainApp: false, onScreen: false, coverUp: false), .none)
    }

    func testCoverComesOffOnlyAfterTheAppStaysHidden() {
        var exposure = BackgroundExposure()
        _ = exposure.tick(id, locked: true, isCurtainApp: false, onScreen: true, coverUp: false)
        XCTAssertEqual(exposure.tick(id, locked: true, isCurtainApp: false, onScreen: false, coverUp: true), .none)
        XCTAssertEqual(exposure.tick(id, locked: true, isCurtainApp: false, onScreen: false, coverUp: true), .uncover)
    }

    func testFlickerBackResetsTheCount() {
        var exposure = BackgroundExposure()
        _ = exposure.tick(id, locked: true, isCurtainApp: false, onScreen: true, coverUp: false)
        _ = exposure.tick(id, locked: true, isCurtainApp: false, onScreen: false, coverUp: true)
        XCTAssertEqual(exposure.tick(id, locked: true, isCurtainApp: false, onScreen: true, coverUp: true), .rehideAndCover)
        XCTAssertEqual(exposure.tick(id, locked: true, isCurtainApp: false, onScreen: false, coverUp: true), .none)
    }

    func testUnlockOrPauseRemovesTheCoverAtOnce() {
        var exposure = BackgroundExposure()
        _ = exposure.tick(id, locked: true, isCurtainApp: false, onScreen: true, coverUp: false)
        XCTAssertEqual(exposure.tick(id, locked: false, isCurtainApp: false, onScreen: true, coverUp: true), .uncover)
        XCTAssertEqual(exposure.tick(id, locked: false, isCurtainApp: false, onScreen: true, coverUp: false), .none)
    }

    func testTheLockCardAppIsLeftToTheCard() {
        var exposure = BackgroundExposure()
        XCTAssertEqual(exposure.tick(id, locked: true, isCurtainApp: true, onScreen: true, coverUp: false), .none)
        XCTAssertEqual(exposure.tick(id, locked: true, isCurtainApp: true, onScreen: true, coverUp: true), .uncover)
    }

    func testAppsAreTrackedSeparately() {
        var exposure = BackgroundExposure()
        _ = exposure.tick(id, locked: true, isCurtainApp: false, onScreen: true, coverUp: false)
        _ = exposure.tick("net.whatsapp.WhatsApp", locked: true, isCurtainApp: false, onScreen: true, coverUp: false)
        _ = exposure.tick(id, locked: true, isCurtainApp: false, onScreen: false, coverUp: true)
        XCTAssertEqual(exposure.tick("net.whatsapp.WhatsApp", locked: true, isCurtainApp: false, onScreen: false, coverUp: true), .none)
        XCTAssertEqual(exposure.tick(id, locked: true, isCurtainApp: false, onScreen: false, coverUp: true), .uncover)
    }

    // T-CVR-01
    func testHideInProgressIsNotCoveredButAnExistingCoverStays() {
        var exposure = BackgroundExposure()
        XCTAssertEqual(exposure.tick(id, locked: true, isCurtainApp: false, onScreen: true, coverUp: false, hideInProgress: true), .none)
        XCTAssertEqual(exposure.tick(id, locked: true, isCurtainApp: false, onScreen: true, coverUp: false, hideInProgress: false), .rehideAndCover)
        XCTAssertEqual(exposure.tick(id, locked: true, isCurtainApp: false, onScreen: true, coverUp: true, hideInProgress: true), .rehideAndCover)
    }
}
