import XCTest
@testable import CahVeil

/// T-CVR-01: the once-a-second checks give macOS 0.5 s to finish a hide (HideGrace).
final class HideGraceTests: XCTestCase {
    private let id = "net.whatsapp.WhatsApp"

    func testWaitsHalfASecondFromTheRequest() {
        var grace = HideGrace()
        grace.asked(id, at: 100)
        XCTAssertTrue(grace.isWaiting(id, at: 100))
        XCTAssertTrue(grace.isWaiting(id, at: 100.272)) // the latest false entry seen
        XCTAssertFalse(grace.isWaiting(id, at: 100.5))
    }

    /// An app that will not hide must not stay uncovered by being asked again and again.
    func testRepeatedRequestsDoNotRestartTheWait() {
        var grace = HideGrace()
        for step in 0..<20 { grace.asked(id, at: 100 + Double(step) * 0.1) }
        XCTAssertFalse(grace.isWaiting(id, at: 100.5))
        XCTAssertFalse(grace.isWaiting(id, at: 102))
    }

    func testNoRequestMeansNoWait() {
        XCTAssertFalse(HideGrace().isWaiting(id, at: 100))
    }

    func testOnceHiddenTheNextRequestWaitsAgain() {
        var grace = HideGrace()
        grace.asked(id, at: 100)
        grace.ended(id)
        XCTAssertFalse(grace.isWaiting(id, at: 100.1)) // coming back by itself is covered at once
        grace.asked(id, at: 200)
        XCTAssertTrue(grace.isWaiting(id, at: 200.1))
    }

    func testAppsThatAreNoLongerLockedAreForgotten() {
        var grace = HideGrace()
        grace.asked(id, at: 100)
        grace.asked("com.apple.Notes", at: 100)
        grace.keep(only: ["com.apple.Notes"])
        XCTAssertFalse(grace.isWaiting(id, at: 100.1))
        XCTAssertTrue(grace.isWaiting("com.apple.Notes", at: 100.1))
    }
}
