import CoreGraphics
import Foundation

/// Reads how long the keyboard, mouse and trackpad have been untouched, every 5 s while
/// running (F-09.3). It reports the time only; the engine decides what locks. Needs no
/// permission and sees no key or click, just the time since the last one.
@MainActor
final class IdleMonitor {
    static let interval: TimeInterval = 5
    var onPoll: ((TimeInterval) -> Void)?
    private var timer: Timer?

    static var idleSeconds: TimeInterval {
        // kCGAnyInputEventType (~0) is not imported into Swift.
        guard let anyInput = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }

    func setRunning(_ running: Bool) {
        if running, timer == nil {
            let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.onPoll?(Self.idleSeconds) }
            }
            timer.tolerance = 1
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !running {
            timer?.invalidate()
            timer = nil
        }
    }
}
