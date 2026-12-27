import Carbon
import XCTest
@testable import CahVeil

/// F-10.9: only macOS ending the session may quit CahVeil without authentication.
final class SessionEndTests: XCTestCase {
    private func event(_ id: Int = Int(kAEQuitApplication), reason: Int?) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(id),
                                           targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        if let reason {
            event.setAttribute(NSAppleEventDescriptor(typeCode: OSType(reason)), forKeyword: AEKeyword(kAEQuitReason))
        }
        return event
    }

    func testSessionEndingReasonsAreRecognised() {
        XCTAssertEqual(SessionEnd(quitEvent: event(reason: Int(kAELogOut))), .logOut)
        XCTAssertEqual(SessionEnd(quitEvent: event(reason: Int(kAEReallyLogOut))), .logOut)
        XCTAssertEqual(SessionEnd(quitEvent: event(reason: Int(kAEShowRestartDialog))), .restart)
        XCTAssertEqual(SessionEnd(quitEvent: event(reason: Int(kAERestart))), .restart)
        XCTAssertEqual(SessionEnd(quitEvent: event(reason: Int(kAEShowShutdownDialog))), .shutDown)
        XCTAssertEqual(SessionEnd(quitEvent: event(reason: Int(kAEShutDown))), .shutDown)
    }

    func testEveryOtherQuitStillNeedsAuthentication() {
        XCTAssertNil(SessionEnd(quitEvent: nil), "Cmd+Q and the menu")
        XCTAssertNil(SessionEnd(quitEvent: event(reason: nil)), "a plain quit from the Dock or AppleScript")
        XCTAssertNil(SessionEnd(quitEvent: event(reason: Int(kAEQuitAll))))
        XCTAssertNil(SessionEnd(quitEvent: event(Int(kAEOpenApplication), reason: Int(kAERestart))))
    }

    func testReopenPassesThePathUntouched() {
        let path = "/Users/tester/Applications/Cah'Veil \"x\".app"
        let arguments = SessionEnd.reopenArguments(appPath: path)
        XCTAssertEqual(arguments.last, path)
        XCTAssertEqual(arguments[1], "sleep 5; /usr/bin/open -g \"$0\" || exec /usr/bin/open -g -b com.cahveil.app")
    }
}
