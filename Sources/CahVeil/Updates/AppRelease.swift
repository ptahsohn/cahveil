import Foundation

/// A release version such as 0.2.0. Compared by number, so 0.10.0 is newer than 0.9.0.
struct AppVersion: Comparable, Equatable, CustomStringConvertible, Sendable {
    let major: Int, minor: Int, patch: Int

    /// Accepts "0.2.0", "v0.2.0" and "0.2". Anything else, including pre-release
    /// suffixes such as "0.2.0-beta", is nil, so it is never offered as an update.
    init?(_ text: String) {
        let bare = text.hasPrefix("v") ? String(text.dropFirst()) : text
        let parts = bare.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part -> Int? in
            part.allSatisfy { ("0"..."9").contains($0) } ? Int(part) : nil
        }
        guard (2...3).contains(parts.count), numbers.count == parts.count else { return nil }
        (major, minor, patch) = (numbers[0], numbers[1], numbers.count == 3 ? numbers[2] : 0)
    }

    var description: String { "\(major).\(minor).\(patch)" }

    static func < (a: AppVersion, b: AppVersion) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }

    static var current: AppVersion? {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap(AppVersion.init)
    }
}

/// A published CahVeil release on GitHub (F-19).
struct AppRelease: Equatable, Sendable {
    static let page = URL(string: "https://github.com/ptahsohn/cahveil/releases")!
    static let latestAPI = URL(string: "https://api.github.com/repos/ptahsohn/cahveil/releases/latest")!

    let version: AppVersion
    /// The DMG, or the releases page when the release has none.
    let download: URL
    /// The DMG's signature. Without it the DMG is not installed in the app (F-19.7).
    var signature: URL? = nil

    private struct Payload: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: String }
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    /// nil when the release is not one to offer: a draft, a pre-release, or an unreadable
    /// version. Throws when the answer is not a release at all.
    static func decode(_ data: Data) throws -> AppRelease? {
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard !payload.draft, !payload.prerelease, let version = AppVersion(payload.tag_name) else { return nil }
        func link(_ asset: Payload.Asset?) -> URL? {
            asset.flatMap { URL(string: $0.browser_download_url) }.flatMap { isOurs($0) ? $0 : nil }
        }
        let dmg = payload.assets.first { $0.name.lowercased().hasSuffix(".dmg") }
        guard let dmg, let download = link(dmg) else { return AppRelease(version: version, download: page) }
        return AppRelease(version: version, download: download,
                          signature: link(payload.assets.first { $0.name == dmg.name + ".sig" }))
    }

    /// The link is opened or downloaded, so it must lead to CahVeil's own releases.
    static func isOurs(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "github.com" && url.path.hasPrefix("/ptahsohn/cahveil/releases/")
            && !url.path.contains("..")
    }
}

/// When to look for a release, and when to show What's New. Pure, so it is unit-tested.
enum UpdateRules {
    static let checkInterval: TimeInterval = 24 * 60 * 60

    static func isCheckDue(lastCheck: Date?, now: Date) -> Bool {
        guard let lastCheck else { return true }
        // A last check in the future means the clock was changed: check again.
        return lastCheck > now || now.timeIntervalSince(lastCheck) >= checkInterval
    }

    enum WhatsNew: Equatable {
        case none
        /// `previous` is nil after an update from 0.1.1 or older, which did not record its version.
        case show(previous: AppVersion?)
    }

    /// Once after an update; never on a first install, a relaunch or a downgrade.
    static func whatsNew(current: AppVersion, lastRun: AppVersion?, isExistingUser: Bool) -> WhatsNew {
        guard let lastRun else { return isExistingUser ? .show(previous: nil) : .none }
        return lastRun < current ? .show(previous: lastRun) : .none
    }
}
