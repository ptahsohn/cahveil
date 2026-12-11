import XCTest
@testable import CahVeil

final class PrivacyModeTests: XCTestCase {
    func testModesAreCardOnlyAndBlackout() {
        XCTAssertEqual(PrivacyMode.allCases.map(\.rawValue), ["minimal", "maximum"])
    }

    func testRetiredVeilModeLoadsAsCardOnly() throws {
        let modes = try JSONDecoder().decode([PrivacyMode].self, from: Data(#"["balanced","maximum","minimal"]"#.utf8))
        XCTAssertEqual(modes, [.minimal, .maximum, .minimal])
    }
}
