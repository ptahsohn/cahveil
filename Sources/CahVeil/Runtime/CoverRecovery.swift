import Foundation

/// Decides, once a second while a lock card is up, what to do with the opaque cover
/// that the runtime adds when a locked app will not stay hidden (F-01.2, F-01.9).
/// Pure, so it is unit-tested; the runtime feeds it what it sees on screen.
///
/// - The app is visible again (not hidden, or a window on screen): hide it and, if the
///   cover is not up, cover every display. This keeps failing closed after the first
///   1.2 s check. While a hide CahVeil just asked for is still in progress (HideGrace)
///   an uncovered app is left to finish hiding.
/// - The cover was added only because the app would not hide, and the app has now been
///   hidden with no window on screen for `settleTicks` checks in a row: take the cover
///   away and leave the card alone, as the user's Card only setting asks.
/// A Blackout the user chose is never removed here.
struct CoverRecovery: Equatable {
    /// Consecutive "hidden, no windows" checks needed before the cover comes off. At one
    /// check a second this outlasts apps that unhide themselves while launching.
    static let settleTicks = 3

    enum Action: Equatable {
        case none
        /// Hide the app again; also cover every display if it is not covered yet.
        case rehideAndCover
        /// Remove the cover that was added as a fallback; keep the card.
        case removeFallbackCover
    }

    private(set) var hiddenStreak = 0

    mutating func tick(appHidden: Bool, appHasWindowsOnScreen: Bool,
                       coverUp: Bool, coverIsFallback: Bool, hideInProgress: Bool = false) -> Action {
        guard appHidden, !appHasWindowsOnScreen else {
            hiddenStreak = 0
            return hideInProgress && !coverUp ? .none : .rehideAndCover
        }
        guard coverUp, coverIsFallback else {
            hiddenStreak = 0
            return .none
        }
        hiddenStreak += 1
        guard hiddenStreak >= Self.settleTicks else { return .none }
        hiddenStreak = 0
        return .removeFallbackCover
    }

    mutating func reset() { hiddenStreak = 0 }
}
