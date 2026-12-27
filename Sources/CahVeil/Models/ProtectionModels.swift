import Foundation

struct ProtectedApplication: Identifiable, Codable, Equatable {
    var id: String { bundleIdentifier }
    let bundleIdentifier: String
    var displayName: String
    var isEnabled: Bool = true
    var privacyMode: PrivacyMode = .minimal
    var relockOnSwitch: Bool = true
    /// Option C: protect every window by default, except windows explicitly excluded by AX identifier.
    var excludedWindowIdentifiers: [String] = []

    private enum CodingKeys: String, CodingKey {
        case bundleIdentifier, displayName, isEnabled, privacyMode, relockOnSwitch, excludedWindowIdentifiers
    }

    init(bundleIdentifier: String, displayName: String, isEnabled: Bool = true,
         privacyMode: PrivacyMode = .minimal, relockOnSwitch: Bool = true,
         excludedWindowIdentifiers: [String] = []) {
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.isEnabled = isEnabled
        self.privacyMode = privacyMode
        self.relockOnSwitch = relockOnSwitch
        self.excludedWindowIdentifiers = excludedWindowIdentifiers
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        bundleIdentifier = try values.decode(String.self, forKey: .bundleIdentifier)
        displayName = try values.decode(String.self, forKey: .displayName)
        isEnabled = try values.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        privacyMode = try values.decodeIfPresent(PrivacyMode.self, forKey: .privacyMode) ?? .minimal
        relockOnSwitch = try values.decodeIfPresent(Bool.self, forKey: .relockOnSwitch) ?? true
        excludedWindowIdentifiers = try values.decodeIfPresent([String].self, forKey: .excludedWindowIdentifiers) ?? []
    }
}

/// How long the Mac may sit untouched before unlocked apps lock again (F-09.3).
/// One setting for every app until profiles and per-app overrides arrive (F-07).
enum IdleTimeout: Int, CaseIterable, Identifiable {
    case oneMinute = 1, twoMinutes = 2, fiveMinutes = 5, tenMinutes = 10
    case fifteenMinutes = 15, thirtyMinutes = 30
    case never = 0

    /// The Home preset's value (FEATURE-SPECS F-07).
    static let standard = IdleTimeout.fiveMinutes

    var id: Int { rawValue }
    /// nil = never.
    var seconds: TimeInterval? { self == .never ? nil : TimeInterval(rawValue * 60) }
    var title: String {
        switch self {
        case .never: "Never"
        case .oneMinute: "1 minute"
        default: "\(rawValue) minutes"
        }
    }
}

enum PrivacyMode: String, Codable, CaseIterable, Identifiable {
    /// The protected app stays hidden; only the CahVeil unlock card is shown.
    case minimal
    /// The app stays hidden and every display is covered as well.
    case maximum

    var id: String { rawValue }
    var title: String {
        switch self {
        case .minimal: "Card only"
        case .maximum: "Blackout"
        }
    }
    var subtitle: String {
        switch self {
        case .minimal: "The app stays hidden; only the CahVeil card shows"
        case .maximum: "Also cover every display completely"
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        // "balanced" was the frosted-veil mode, retired in favour of Card only.
        self = PrivacyMode(rawValue: raw) ?? .minimal
    }
}
