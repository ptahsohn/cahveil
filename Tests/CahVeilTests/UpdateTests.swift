import XCTest
@testable import CahVeil

/// F-19: finding a release, staying quiet when updates are off, and What's New.
final class UpdateTests: XCTestCase {
    private let v011 = AppVersion("0.1.1")!, v020 = AppVersion("0.2.0")!
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func json(tag: String = "v0.2.0", draft: Bool = false, prerelease: Bool = false,
                      asset: String? = "https://github.com/ptahsohn/cahveil/releases/download/v0.2.0/CahVeil-0.2.0.dmg") -> Data {
        let assets = asset.map { #"[{"name":"notes.txt","browser_download_url":"https://github.com/x"},{"name":"CahVeil.dmg","browser_download_url":"\#($0)"}]"# } ?? "[]"
        return Data(#"{"tag_name":"\#(tag)","draft":\#(draft),"prerelease":\#(prerelease),"assets":\#(assets),"extra":1}"#.utf8)
    }

    // MARK: Versions

    func testVersionsCompareByNumber() {
        XCTAssertLessThan(AppVersion("0.9.0")!, AppVersion("0.10.0")!)
        XCTAssertLessThan(AppVersion("0.9.9")!, AppVersion("1.0.0")!)
        XCTAssertEqual(AppVersion("v0.2")!, v020)
        XCTAssertEqual(v020.description, "0.2.0")
    }

    func testUnreadableVersionsAreRejected() {
        for text in ["", "v", "1", "0.2.0-beta", "0..2", "0.2.0.1", "a.b.c", "0.-2.0", "+1.0", "latest"] {
            XCTAssertNil(AppVersion(text), text)
        }
    }

    // MARK: GitHub's answer

    func testReleaseLinksToItsDiskImage() throws {
        let release = try AppRelease.decode(json())
        XCTAssertEqual(release?.version, v020)
        XCTAssertEqual(release?.download.lastPathComponent, "CahVeil-0.2.0.dmg")
    }

    func testDraftsPreReleasesAndOddTagsAreNotOffered() throws {
        XCTAssertNil(try AppRelease.decode(json(draft: true)))
        XCTAssertNil(try AppRelease.decode(json(prerelease: true)))
        XCTAssertNil(try AppRelease.decode(json(tag: "nightly")))
        XCTAssertThrowsError(try AppRelease.decode(Data("<html>".utf8)))
    }

    func testDownloadOnlyEverOpensCahVeilsReleases() throws {
        for asset in [nil, "https://example.com/CahVeil.dmg", "http://github.com/ptahsohn/cahveil/releases/download/a.dmg",
                      "https://github.com/someone/else/releases/download/a.dmg", "file:///tmp/a.dmg",
                      "https://github.com.example.com/ptahsohn/cahveil/releases/download/a.dmg"] {
            XCTAssertEqual(try AppRelease.decode(json(asset: asset))?.download, AppRelease.page, asset ?? "no asset")
        }
    }

    // MARK: Rules

    func testCheckIsDueOnceADay() {
        XCTAssertTrue(UpdateRules.isCheckDue(lastCheck: nil, now: t0))
        XCTAssertFalse(UpdateRules.isCheckDue(lastCheck: t0, now: t0.addingTimeInterval(86_399)))
        XCTAssertTrue(UpdateRules.isCheckDue(lastCheck: t0, now: t0.addingTimeInterval(86_400)))
        XCTAssertTrue(UpdateRules.isCheckDue(lastCheck: t0.addingTimeInterval(500), now: t0)) // clock set back
    }

    func testWhatsNewShowsOnlyAfterAnUpdate() {
        func rule(_ last: AppVersion?, _ existing: Bool) -> UpdateRules.WhatsNew {
            UpdateRules.whatsNew(current: v020, lastRun: last, isExistingUser: existing)
        }
        XCTAssertEqual(rule(v011, true), .show(previous: v011))
        XCTAssertEqual(rule(nil, true), .show(previous: nil))    // from 0.1.1, which kept no version
        XCTAssertEqual(rule(nil, false), .none)                  // first install
        XCTAssertEqual(rule(v020, true), .none)                  // relaunch
        XCTAssertEqual(rule(AppVersion("0.3.0"), true), .none)   // downgrade
    }

    // MARK: Checker

    @MainActor
    private func checker(downloader: UpdateChecker.Downloader? = nil,
                         _ result: @escaping () async throws -> AppRelease?) -> UpdateChecker {
        let name = "cahveil.tests.update.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return UpdateChecker(defaults: defaults, current: v011, fetch: result, downloader: downloader)
    }

    @MainActor
    func testNewerReleaseIsOfferedAndSameVersionIsNot() async {
        let newer = AppRelease(version: v020, download: AppRelease.page)
        let a = checker { newer }
        await a.check(byUser: false, now: t0)
        XCTAssertEqual(a.available, newer)
        XCTAssertEqual(a.lastCheck, t0)

        let same = AppRelease(version: v011, download: AppRelease.page)
        let b = checker { same }
        await b.check(byUser: true, now: t0)
        XCTAssertNil(b.available)
        XCTAssertEqual(b.status, .upToDate)
    }

    @MainActor
    func testAutomaticOffMakesNoRequestAndClearsTheOffer() async {
        var requests = 0
        let newer = AppRelease(version: v020, download: AppRelease.page)
        let c = checker { requests += 1; return newer }
        await c.checkIfDue(atLaunch: true, now: t0)
        XCTAssertEqual(requests, 1)
        c.setAutomatic(false)
        XCTAssertNil(c.available)
        await c.checkIfDue(atLaunch: true, now: t0.addingTimeInterval(10 * 86_400))
        XCTAssertEqual(requests, 1, "contacted GitHub with automatic updates off")
        await c.check(byUser: true, now: t0) // Check Now still works
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(c.available, newer)
    }

    @MainActor
    func testFailedChecksAreQuietUnlessTheUserAsked() async {
        let c = checker { throw URLError(.notConnectedToInternet) }
        await c.check(byUser: false, now: t0)
        XCTAssertEqual(c.status, .idle)
        XCTAssertNil(c.lastCheck, "a failed check must be tried again")
        await c.check(byUser: true, now: t0)
        XCTAssertEqual(c.status, .failed)
    }

    // MARK: Download in the app

    private var signed: AppRelease {
        AppRelease(version: v020, download: AppRelease.page, signature: AppRelease.page)
    }
    private let dmg = URL(fileURLWithPath: "/nonexistent/CahVeil-0.2.0.dmg")

    /// Lets the download task run until it leaves the downloading state.
    @MainActor
    private func settle(_ c: UpdateChecker) async {
        for _ in 0..<1000 {
            guard case .downloading = c.package else { return }
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    @MainActor
    func testAutomaticUpdatesDownloadQuietlyAndWaitForRestart() async {
        let (release, file) = (signed, dmg)
        let c = checker(downloader: { _, _ in file }) { release }
        XCTAssertNil(c.beginInstall())
        await c.check(byUser: false, now: t0)
        await settle(c)
        XCTAssertEqual(c.package, .ready(file))
        XCTAssertEqual(c.beginInstall()?.dmg, file)
        XCTAssertEqual(c.package, .installing)
        XCTAssertNil(c.beginInstall(), "installed twice")
        c.installPostponed(file)
        XCTAssertEqual(c.package, .ready(file))
        c.setAutomatic(false)
        XCTAssertEqual(c.package, .none)
    }

    @MainActor
    func testWithAutomaticOffNothingDownloadsUntilAsked() async {
        let (release, file) = (signed, dmg)
        var downloads = 0
        let c = checker(downloader: { _, _ in downloads += 1; return file }) { release }
        c.setAutomatic(false)
        await c.check(byUser: true, now: t0)
        XCTAssertEqual(c.available, release)
        XCTAssertEqual(c.package, .none)
        c.download()
        await settle(c)
        XCTAssertEqual(c.package, .ready(file))
        XCTAssertEqual(downloads, 1)
    }

    @MainActor
    func testOnlyABadSignatureIsReportedWhenNobodyAsked() async {
        let release = signed
        let offline = checker(downloader: { _, _ in throw UpdateFailure.download }) { release }
        await offline.check(byUser: false, now: t0)
        await settle(offline)
        XCTAssertEqual(offline.package, .none)
        offline.download()
        await settle(offline)
        XCTAssertEqual(offline.package, .failed(.download))

        let forged = checker(downloader: { _, _ in throw UpdateFailure.signature }) { release }
        await forged.check(byUser: false, now: t0)
        await settle(forged)
        XCTAssertEqual(forged.package, .failed(.signature))
        XCTAssertNil(forged.beginInstall())
    }

    @MainActor
    func testACancelledDownloadNeverBecomesReady() async {
        let (release, file) = (signed, dmg)
        let c = checker(downloader: { _, _ in
            try? await Task.sleep(nanoseconds: 20_000_000)
            return file
        }) { release }
        await c.check(byUser: false, now: t0)
        XCTAssertEqual(c.package, .downloading(0))
        c.cancelDownload()
        try? await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(c.package, .none)
    }

    @MainActor
    func testAnUnsignedReleaseIsNotDownloadedInTheApp() async {
        let file = dmg
        let release = AppRelease(version: v020, download: AppRelease.page)
        let c = checker(downloader: { _, _ in file }) { release }
        await c.check(byUser: false, now: t0)
        XCTAssertFalse(c.installsInApp)
        XCTAssertEqual(c.package, .none)
    }

    // MARK: Artwork

    func testArtworkIsRepeatableAndDiffersByVersion() {
        func draw(_ v: AppVersion) -> [UInt8] {
            let mask = (0..<(78 * 40)).map { Float($0 % 78 > 30 && $0 % 78 < 50 ? 1 : 0) }
            return RidgeField(version: v, width: 78, height: 40, mask: mask).pixels(progress: 1)
        }
        XCTAssertEqual(draw(v020), draw(v020))
        XCTAssertNotEqual(draw(v020), draw(v011))
        XCTAssertEqual(draw(v020).count, 78 * 40 * 4)
    }

    func testArtworkFollowsLightAndDarkMode() {
        let empty = [Float](repeating: 0, count: 78 * 40)
        func brightness(_ onLight: Bool) -> Int {
            let bytes = RidgeField(version: v020, width: 78, height: 40, mask: empty, onLight: onLight).pixels(progress: 1)
            return bytes.reduce(0) { $0 + Int($1) } / bytes.count
        }
        XCTAssertGreaterThan(brightness(true), 180)
        XCTAssertLessThan(brightness(false), 100)
    }
}
