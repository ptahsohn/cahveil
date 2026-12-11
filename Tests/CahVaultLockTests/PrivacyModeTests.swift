import XCTest
@testable import CahVaultLock

final class PrivacyModeTests: XCTestCase {
    func testAllAdaptiveModesAreAvailable() {
        XCTAssertEqual(Set(PrivacyMode.allCases.map(\.rawValue)), Set(["minimal", "balanced", "maximum"]))
    }
}
