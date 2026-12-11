import XCTest
@testable import CahVeil

final class PrivacyModeTests: XCTestCase {
    func testAllAdaptiveModesAreAvailable() {
        XCTAssertEqual(Set(PrivacyMode.allCases.map(\.rawValue)), Set(["minimal", "balanced", "maximum"]))
    }
}
