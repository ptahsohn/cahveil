import Foundation

/// Locked apps that macOS will not hide while they are in the background (F-01.10).
///
/// On a second display a full-screen app keeps its own Space on screen, and macOS
/// ignores `hide()` for it. The keyboard guard already blocks its input, but its
/// content stays visible. Once a second (and right after a hide fails) the runtime
/// asks this helper what to do for every tracked app that is not the lock card's app:
/// cover the displays it is on, or take that cover away once it has really gone.
/// Pure and deterministic, so it is unit-tested apart from AppKit.
struct BackgroundExposure: Equatable {
    /// Consecutive "not on screen" checks before a cover comes off, so an app that
    /// flickers back while hiding does not flash its content.
    static let settleTicks = 2

    enum Action: Equatable {
        case none
        /// Hide the app again and cover the displays its windows are on.
        case rehideAndCover
        /// Take this app's cover away.
        case uncover
    }

    private(set) var hiddenStreak: [String: Int] = [:]

    /// - Parameters:
    ///   - locked: the app is tracked, not unlocked, and protection is not paused.
    ///   - isCurtainApp: the lock card is up for this app; the card's own cover handles it.
    ///   - onScreen: the app is not hidden or still has windows on screen.
    ///   - coverUp: a background cover is showing for this app.
    ///   - hideInProgress: CahVeil asked for the hide less than 0.5 s ago (HideGrace).
    mutating func tick(_ bundleIdentifier: String, locked: Bool, isCurtainApp: Bool,
                       onScreen: Bool, coverUp: Bool, hideInProgress: Bool = false) -> Action {
        guard locked, !isCurtainApp else {
            hiddenStreak[bundleIdentifier] = nil
            return coverUp ? .uncover : .none
        }
        if onScreen {
            hiddenStreak[bundleIdentifier] = 0
            return hideInProgress && !coverUp ? .none : .rehideAndCover
        }
        guard coverUp else {
            hiddenStreak[bundleIdentifier] = nil
            return .none
        }
        let streak = (hiddenStreak[bundleIdentifier] ?? 0) + 1
        guard streak >= Self.settleTicks else {
            hiddenStreak[bundleIdentifier] = streak
            return .none
        }
        hiddenStreak[bundleIdentifier] = nil
        return .uncover
    }

    /// Forget an app (it quit, or was delisted).
    mutating func forget(_ bundleIdentifier: String) { hiddenStreak[bundleIdentifier] = nil }
}
