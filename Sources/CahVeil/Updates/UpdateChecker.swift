import AppKit

/// Asks GitHub for the latest CahVeil release (F-19). This is CahVeil's only network
/// request. With automatic updates off it is made only when the user presses Check Now.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    enum Status: Equatable { case idle, checking, upToDate, failed }

    @Published private(set) var automatic: Bool
    /// A release newer than this copy, waiting for the user.
    @Published private(set) var available: AppRelease?
    /// The user opened the download, so the next step is installing it.
    @Published private(set) var downloadOpened = false
    @Published private(set) var status: Status = .idle
    @Published private(set) var lastCheck: Date?

    let current: AppVersion?
    private let defaults: UserDefaults
    private let fetch: () async throws -> AppRelease?
    private var timer: Timer?
    private static let automaticKey = "cahveil.automaticUpdates"
    private static let lastCheckKey = "cahveil.lastUpdateCheck"

    init(defaults: UserDefaults = .standard, current: AppVersion? = .current,
         fetch: @escaping () async throws -> AppRelease? = UpdateChecker.fetchLatest) {
        self.defaults = defaults
        self.current = current
        self.fetch = fetch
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
        guard status != .checking else { return }
        status = .checking
        do {
            let release = try await fetch()
            // Switched off while the request was on its way: stay quiet.
            guard byUser || automatic else { status = .idle; return }
            lastCheck = now
            defaults.set(now, forKey: Self.lastCheckKey)
            let newer = release.flatMap { found in current.map { found.version > $0 } == true ? found : nil }
            if newer != available { downloadOpened = false }
            available = newer
            status = newer == nil ? .upToDate : .idle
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
            available = nil
            downloadOpened = false
            status = .idle
        }
    }

    func openDownload() {
        guard let available else { return }
        NSWorkspace.shared.open(available.download)
        downloadOpened = true
    }

    /// nil when GitHub has no published release (404).
    nonisolated static func fetchLatest() async throws -> AppRelease? {
        let config = URLSessionConfiguration.ephemeral // no cookies, nothing cached on disk
        config.timeoutIntervalForRequest = 20
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: AppRelease.latestAPI)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // Without this, macOS would send CahVeil's version and the system's.
        request.setValue("CahVeil", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return try AppRelease.decode(data)
        case 404: return nil
        default: throw URLError(.badServerResponse)
        }
    }
}
