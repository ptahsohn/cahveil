import Foundation

struct ProtectedApplication: Identifiable, Codable, Equatable {
    var id: String { bundleIdentifier }
    let bundleIdentifier: String
    var displayName: String
    var isEnabled: Bool = true
    var privacyMode: PrivacyMode = .balanced
    var relockOnSwitch: Bool = true
    /// Option C: protect every window by default, except windows explicitly excluded by AX identifier.
    var excludedWindowIdentifiers: [String] = []

    private enum CodingKeys: String, CodingKey {
        case bundleIdentifier, displayName, isEnabled, privacyMode, relockOnSwitch, excludedWindowIdentifiers
    }

    init(bundleIdentifier: String, displayName: String, isEnabled: Bool = true,
         privacyMode: PrivacyMode = .balanced, relockOnSwitch: Bool = true,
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
        privacyMode = try values.decodeIfPresent(PrivacyMode.self, forKey: .privacyMode) ?? .balanced
        relockOnSwitch = try values.decodeIfPresent(Bool.self, forKey: .relockOnSwitch) ?? true
        excludedWindowIdentifiers = try values.decodeIfPresent([String].self, forKey: .excludedWindowIdentifiers) ?? []
    }
}

enum PrivacyMode: String, Codable, CaseIterable, Identifiable {
    case minimal, balanced, maximum
    var id: String { rawValue }
    var title: String {
        switch self {
        case .minimal: "Card only"
        case .balanced: "Veil"
        case .maximum: "Blackout"
        }
    }
    var subtitle: String {
        switch self {
        case .minimal: "Lock card only"
        case .balanced: "Lock card over a frosted veil on every display"
        case .maximum: "Lock card over an opaque cover on every display"
        }
    }
}
