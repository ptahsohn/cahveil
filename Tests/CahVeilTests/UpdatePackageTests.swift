import CryptoKit
import XCTest
@testable import CahVeil

/// F-19.7: what CahVeil accepts as an update of itself.
final class UpdatePackageTests: XCTestCase {
    private let v020 = AppVersion("0.2.0")!
    private let macOS14 = OperatingSystemVersion(majorVersion: 14, minorVersion: 2, patchVersion: 1)

    func testOnlyTheReleaseKeySignsAnUpdate() throws {
        let key = Curve25519.Signing.PrivateKey(), other = Curve25519.Signing.PrivateKey()
        let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
        let file = Data("disk image".utf8)
        func sig(_ k: Curve25519.Signing.PrivateKey) throws -> Data {
            Data((try k.signature(for: file).base64EncodedString() + "\n").utf8)
        }
        let good = try sig(key)
        XCTAssertTrue(UpdatePackage.isSigned(file, signature: good, publicKey: publicKey))
        XCTAssertFalse(UpdatePackage.isSigned(file + Data([0]), signature: good, publicKey: publicKey))
        XCTAssertFalse(UpdatePackage.isSigned(file, signature: try sig(other), publicKey: publicKey))
        for junk in ["", "AAAA", "not base64"] {
            XCTAssertFalse(UpdatePackage.isSigned(file, signature: Data(junk.utf8), publicKey: publicKey), junk)
        }
        XCTAssertFalse(UpdatePackage.isSigned(file, signature: good, publicKey: ""), "no key built in")
    }

    /// Empty until the key is created; after that it must be a usable key.
    func testTheBuiltInKeyIsEmptyOrValid() throws {
        guard !UpdateKey.publicKey.isEmpty else { return }
        let raw = try XCTUnwrap(Data(base64Encoded: UpdateKey.publicKey))
        XCTAssertNoThrow(try Curve25519.Signing.PublicKey(rawRepresentation: raw))
    }

    func testOnlyTheOfferedVersionOfCahVeilIsInstalled() {
        func ok(_ id: String = "com.cahveil.app", _ version: String = "0.2.0", _ minimum: String? = "13.0") -> Bool {
            var info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version]
            info["LSMinimumSystemVersion"] = minimum
            return UpdatePackage.isOffered(info: info, bundleIdentifier: "com.cahveil.app", offered: v020, system: macOS14)
        }
        XCTAssertTrue(ok())
        XCTAssertTrue(ok("com.cahveil.app", "0.2.0", "14.2.1"))
        XCTAssertTrue(ok("com.cahveil.app", "0.2.0", nil))
        XCTAssertFalse(ok("com.example.app"))
        XCTAssertFalse(ok("com.cahveil.app", "0.1.1"), "an old signed release passed off as a new one")
        XCTAssertFalse(ok("com.cahveil.app", "0.3.0"))
        XCTAssertFalse(ok("com.cahveil.app", "0.2.0", "15"), "would not open on this macOS")
    }

    func testRelaunchWaitsForThisCopyAndQuotesThePath() {
        let script = UpdatePackage.relaunchScript(pid: 42, appPath: "/Applications/It's $(x).app")
        XCTAssertTrue(script.contains("kill -0 42 "))
        XCTAssertTrue(script.hasSuffix("; /usr/bin/open '/Applications/It'\\''s $(x).app'"))
    }

    /// The swap must not hand the old copy's quarantine flag to the new one.
    func testReplacingAQuarantinedCopyLeavesACleanOne() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("cahveil-update-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: folder) }
        let app = folder.appendingPathComponent("CahVeil.app", isDirectory: true)
        let staged = folder.appendingPathComponent("staged/CahVeil.app", isDirectory: true)
        for (place, text) in [(app, "old"), (staged, "new")] {
            try files.createDirectory(at: place, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: place.appendingPathComponent("version"))
        }
        let flag = "0083;00000000;Browser;"
        XCTAssertEqual(setxattr(app.path, "com.apple.quarantine", flag, flag.utf8.count, 0, 0), 0)

        try UpdatePackage.replace(app, with: staged)
        XCTAssertEqual(try String(contentsOf: app.appendingPathComponent("version"), encoding: .utf8), "new")
        XCTAssertLessThan(getxattr(app.path, "com.apple.quarantine", nil, 0, 0, 0), 0, "still quarantined")
        XCTAssertFalse(files.fileExists(atPath: staged.path))
    }

    func testACopyMovedByMacOSIsNotReplaced() {
        XCTAssertFalse(UpdatePackage.canReplace(URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/y/d/CahVeil.app")))
        XCTAssertFalse(UpdatePackage.canReplace(URL(fileURLWithPath: "/nonexistent/CahVeil.app")))
    }
}
