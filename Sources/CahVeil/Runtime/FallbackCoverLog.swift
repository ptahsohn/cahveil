import Foundation

/// Pairs the security events for covers CahVeil adds because an app would not hide:
/// one `degradedEntered` when a cover goes up and one `degradedCleared`, with the reason,
/// when it ends, whichever way it ends (F-01.9, F-01.10, F-11). It only keeps the log
/// honest; it never decides whether a cover is up.
struct FallbackCoverLog: Equatable {
    enum Kind: String, CaseIterable {
        /// The cover under the lock card.
        case card
        /// The cover over a locked app showing in the background, for example on a second display.
        case background

        var enteredReason: String { self == .card ? "hideFailed" : "backgroundHideFailed" }
        var hiddenReason: String { self == .card ? "appHidden" : "backgroundAppHidden" }
    }

    private var up: [Kind: Set<String>] = [:]

    mutating func began(_ kind: Kind, _ bundleIdentifier: String) -> SecurityEventRecord? {
        guard up[kind, default: []].insert(bundleIdentifier).inserted else { return nil }
        return .init(.degradedEntered, bundleIdentifier, ["reason": kind.enteredReason])
    }

    mutating func ended(_ kind: Kind, _ bundleIdentifier: String, reason: String) -> SecurityEventRecord? {
        guard up[kind]?.remove(bundleIdentifier) != nil else { return nil }
        return .init(.degradedCleared, bundleIdentifier, ["reason": reason])
    }

    /// Ends every cover of this kind that is not on screen any more. The reason comes from
    /// what the engine decided about the app.
    mutating func sync(_ kind: Kind, stillUp: Set<String>, state: PolicyState) -> [SecurityEventRecord] {
        up[kind, default: []].subtracting(stillUp).sorted().compactMap {
            ended(kind, $0, reason: Self.endReason(for: $0, kind, state))
        }
    }

    /// CahVeil itself is quitting and takes its covers with it.
    mutating func endAll(reason: String) -> [SecurityEventRecord] {
        Kind.allCases.flatMap { kind in
            up[kind, default: []].sorted().compactMap { ended(kind, $0, reason: reason) }
        }
    }

    static func endReason(for bundleIdentifier: String, _ kind: Kind, _ state: PolicyState) -> String {
        if state.policies[bundleIdentifier] == nil { return "delisted" }
        guard let app = state.apps[bundleIdentifier] else { return "appQuit" }
        if case .paused = state.mode { return "paused" }
        if case .unlocked = app.lock { return "unlocked" }
        // The lock card took over from the background cover.
        if kind == .background, state.curtainApp == bundleIdentifier { return "cardShown" }
        return "dismissed" // Not Now, card timeout, emergency key, another Space or app
    }
}
