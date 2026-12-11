import Foundation
import LocalAuthentication

/// Runs LocalAuthentication requests for the policy runtime.
///
/// App unlocks use **embedded Touch ID**: the fingerprint prompt is drawn inside
/// CahVaultLock's own lock card (`LAAuthenticationView`), so there is one card on
/// screen instead of the lock card plus a separate system dialog, and nothing can
/// steal focus from the Touch ID prompt. "Use Password" (or a Mac without Touch ID)
/// falls back to the system `.deviceOwnerAuthentication` dialog with the Mac password.
/// Privileged actions (quit, pause, settings) always use the system dialog.
@MainActor
final class AuthenticationService {
    private struct Request {
        var context: LAContext
        let reason: String
        let completion: @MainActor (AuthOutcome) -> Void
        var usingSystemDialog: Bool
    }

    private var requests: [UUID: Request] = [:]

    /// True while a system password / Touch ID dialog is on screen. The lock card
    /// must not take focus from it.
    var isShowingSystemDialog: Bool { requests.values.contains { $0.usingSystemDialog } }

    static var canUseTouchID: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    /// Unlock request with embedded Touch ID. `attach` receives the context that the
    /// lock card must show in an `LAAuthenticationView` before evaluation starts, or
    /// nil when Touch ID is unavailable and the system password dialog is used.
    func authenticateEmbedded(requestID: UUID, reason: String,
                              attach: (LAContext?) -> Void,
                              completion: @escaping @MainActor (AuthOutcome) -> Void) {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
            attach(nil)
            authenticateWithSystemDialog(requestID: requestID, reason: reason, completion: completion)
            return
        }
        requests[requestID] = Request(context: context, reason: reason, completion: completion, usingSystemDialog: false)
        attach(context)
        let contextID = ObjectIdentifier(context)
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { [weak self] success, error in
            let code = (error as? LAError)?.code
            Task { @MainActor in
                guard let self, let request = self.requests[requestID], ObjectIdentifier(request.context) == contextID else { return }
                if success { return self.finish(requestID, .success) }
                switch code {
                case .userFallback?, .biometryLockout?:
                    self.switchToPassword(requestID: requestID)
                case .userCancel?, .systemCancel?, .appCancel?:
                    self.finish(requestID, .cancelled)
                default:
                    self.finish(requestID, .failed)
                }
            }
        }
    }

    /// Replaces a pending embedded Touch ID request with the system password dialog.
    func switchToPassword(requestID: UUID) {
        guard let request = requests[requestID], !request.usingSystemDialog else { return }
        request.context.invalidate()
        requests[requestID] = nil
        authenticateWithSystemDialog(requestID: requestID, reason: request.reason, completion: request.completion)
    }

    /// System dialog: Touch ID with the Mac password as fallback.
    func authenticateWithSystemDialog(requestID: UUID, reason: String,
                                      completion: @escaping @MainActor (AuthOutcome) -> Void) {
        let context = LAContext()
        context.localizedFallbackTitle = "Use Mac Password"
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            completion(.failed)
            return
        }
        requests[requestID] = Request(context: context, reason: reason, completion: completion, usingSystemDialog: true)
        let contextID = ObjectIdentifier(context)
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [weak self] success, error in
            let code = (error as? LAError)?.code
            Task { @MainActor in
                guard let self, let request = self.requests[requestID], ObjectIdentifier(request.context) == contextID else { return }
                if success { return self.finish(requestID, .success) }
                switch code {
                case .userCancel?, .systemCancel?, .appCancel?:
                    self.finish(requestID, .cancelled)
                default:
                    self.finish(requestID, .failed)
                }
            }
        }
    }

    func cancel(requestID: UUID) {
        requests.removeValue(forKey: requestID)?.context.invalidate()
    }

    private func finish(_ requestID: UUID, _ outcome: AuthOutcome) {
        guard let request = requests.removeValue(forKey: requestID) else { return }
        request.completion(outcome)
    }
}
