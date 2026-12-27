import AppKit

/// Asks GitHub for the latest CahVeil release and downloads it (F-19). These are CahVeil's
/// only network requests. With automatic updates off they are made only when the user
/// presses Check Now or Download.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker(downloader: canInstall ? UpdatePackage.download : nil)

    /// Fetches a release and returns its DMG once proven genuine. Reports progress from 0 to 1.
    typealias Downloader = (AppRelease, @escaping @Sendable (Double) -> Void) async throws -> URL

    /// Otherwise Download opens the browser.
    private static var canInstall: Bool {
        !UpdateKey.publicKey.isEmpty && UpdatePackage.canReplace(Bundle.main.bundleURL)
    }

    enum Status: Equatable { case idle, checking, upToDate, failed }

    /// How far the available release is on its way into this Mac.
    enum Package: Equatable {
        case none
        case downloading(Double)
        /// The DMG, downloaded and proven genuine. Waits for Restart.
        case ready(URL)
        case installing
        case failed(UpdateFailure)
    }

    @Published private(set) var automatic: Bool
    /// A release newer than this copy, waiting for the user.
    @Published private(set) var available: AppRelease?
    @Published private(set) var package: Package = .none
    /// The user opened the download in the browser, so the next step is installing it.
    @Published private(set) var downloadOpened = false
    @Published private(set) var status: Status = .idle
    @Published private(set) var lastCheck: Date?

    let current: AppVersion?
    private let defaults: UserDefaults
    private let fetch: () async throws -> AppRelease?
    private let downloader: Downloader?
    private var downloadTask: Task<Void, Never>?
    private var timer: Timer?
    private static let automaticKey = "cahveil.automaticUpdates"
    private static let lastCheckKey = "cahveil.lastUpdateCheck"

    init(defaults: UserDefaults = .standard, current: AppVersion? = .current,
         fetch: @escaping () async throws -> AppRelease? = UpdateChecker.fetchLatest,
         downloader: Downloader? = nil) {
        self.defaults = defaults
        self.current = current
        self.fetch = fetch
        self.downloader = downloader
        automatic = defaults.object(forKey: Self.automaticKey) as? Bool ?? true
        lastCheck = defaults.object(forKey: Self.lastCheckKey) as? Date
    }

    /// Looks shortly after launch, then every hour whether the daily check is due. A
    /// failed check is not counted, so it is tried again an hour later.
    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.checkIfDue() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            Task { @MainActor in await self?.checkIfDue(atLaunch: true) }
        }
    }

    /// At launch the answer of an earlier run is gone, so look again whatever its age.
    func checkIfDue(atLaunch: Bool = false, now: Date = Date()) async {
        guard automatic, atLaunch || UpdateRules.isCheckDue(lastCheck: lastCheck, now: now) else { return }
        await check(byUser: false, now: now)
    }

    func check(byUser: Bool, now: Date = Date()) async {
        guard status != .checking, package != .installing else { return }
        status = .checking
        do {
            let release = try await fetch()
            // Switched off, or Restart pressed, while the request was on its way: stay quiet.
            guard byUser || automatic, package != .installing else { status = .idle; return }
            lastCheck = now
            defaults.set(now, forKey: Self.lastCheckKey)
            let newer = release.flatMap { found in current.map { found.version > $0 } == true ? found : nil }
            if newer != available {
                downloadOpened = false
                discardPackage()
            }
            available = newer
            status = newer == nil ? .upToDate : .idle
            if automatic, installsInApp, package == .none { startDownload(byUser: false) }
        } catch {
            // An automatic check that fails (offline, for example) says nothing.
            status = byUser ? .failed : .idle
        }
    }

    /// Changes no lock, so it needs no Touch ID. Off also takes back what is showing.
    func setAutomatic(_ on: Bool) {
        automatic = on
        defaults.set(on, forKey: Self.automaticKey)
        if on {
            Task { await check(byUser: false) }
        } else {
            guard package != .installing else { return }
            discardPackage()
            available = nil
            downloadOpened = false
            status = .idle
        }
    }

    // MARK: Download and install in the app

    /// The release is signed and this copy can replace itself.
    var installsInApp: Bool { downloader != nil && available?.signature != nil }

    /// The Download button, and Try Again.
    func download() {
        if installsInApp, package != .failed(.replace) { startDownload(byUser: true) } else { openDownload() }
    }

    private func startDownload(byUser: Bool) {
        guard let downloader, let release = available else { return }
        discardPackage()
        package = .downloading(0)
        downloadTask = Task { [weak self] in
            let result: Package
            do {
                result = .ready(try await downloader(release) { [weak self] done in
                    Task { @MainActor [weak self] in self?.showProgress(done, of: release) }
                })
            } catch {
                let failure = error as? UpdateFailure ?? .download
                // A download nobody asked for that fails (offline, for example) says nothing.
                result = failure == .download && !byUser ? .none : .failed(failure)
            }
            guard !Task.isCancelled else { return }
            self?.package = result
        }
    }

    private func showProgress(_ done: Double, of release: AppRelease) {
        guard case .downloading(let shown) = package, release == available, done > shown else { return }
        package = .downloading(done)
    }

    func cancelDownload() {
        guard case .downloading = package else { return }
        discardPackage()
    }

    private func discardPackage() {
        downloadTask?.cancel()
        downloadTask = nil
        if case .ready = package { UpdatePackage.deleteDownloads() }
        package = .none
    }

    /// Restart was authorised. nil when nothing is ready.
    func beginInstall() -> (release: AppRelease, dmg: URL)? {
        guard case .ready(let dmg) = package, let available else { return nil }
        package = .installing
        return (available, dmg)
    }

    func installFailed(_ failure: UpdateFailure) {
        UpdatePackage.deleteDownloads()
        package = .failed(failure)
    }

    /// Restart was given up, but the download is still good.
    func installPostponed(_ dmg: URL) { package = .ready(dmg) }

    func openDownload() {
        guard let available else { return }
        NSWorkspace.shared.open(available.download)
        downloadOpened = true
    }

    nonisolated static func sessionConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral // no cookies, nothing cached on disk
        config.timeoutIntervalForRequest = 20
        // Without this, macOS would send CahVeil's version and the system's.
        config.httpAdditionalHeaders = ["User-Agent": "CahVeil"]
        return config
    }

    /// nil when GitHub has no published release (404).
    nonisolated static func fetchLatest() async throws -> AppRelease? {
        let session = URLSession(configuration: sessionConfiguration())
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: AppRelease.latestAPI)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return try AppRelease.decode(data)
        case 404: return nil
        default: throw URLError(.badServerResponse)
        }
    }
}
