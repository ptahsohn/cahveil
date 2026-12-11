import Foundation
import LocalAuthentication

/// Runs LocalAuthentication requests on behalf of the policy runtime.
/// Touch ID where available, with the Mac account password as the system-managed
/// fallback (`.deviceOwnerAuthentication`). A CahVaultLock password arrives in 0.4.
@MainActor
final class AuthenticationService {
    private var contexts: [UUID: LAContext] = [:]

    func authenticate(requestID: UUID, reason: String, completion: @escaping @MainActor (AuthOutcome) -> Void) {
        let context = LAContext()
        context.localizedFallbackTitle = "Use Mac Password"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            completion(.failed)
            return
        }
        contexts[requestID] = context
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [weak self] success, error in
            let outcome: AuthOutcome
            if success {
                outcome = .success
            } else if let laError = error as? LAError,
                      [.userCancel, .systemCancel, .appCancel].contains(laError.code) {
                outcome = .cancelled
            } else {
                outcome = .failed
            }
            Task { @MainActor in
                // A request cancelled by the engine has already been removed; drop its result.
                guard self?.contexts.removeValue(forKey: requestID) != nil else { return }
                completion(outcome)
            }
        }
    }

    func cancel(requestID: UUID) {
        contexts.removeValue(forKey: requestID)?.invalidate()
    }
}
