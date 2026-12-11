import Foundation
import LocalAuthentication

/// Uses macOS LocalAuthentication: Touch ID when available, with the Mac account
/// password as the system-managed fallback. A separate CahVaultLock password is a later milestone.
final class AuthenticationService {
    static let shared = AuthenticationService()
    private var activeContext: LAContext?
    private init() {}

    func authenticate(reason: String = "Unlock this protected application", completion: @escaping (Bool) -> Void) {
        let context = LAContext()
        context.localizedFallbackTitle = "Use Mac Password"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            DispatchQueue.main.async { completion(false) }
            return
        }
        activeContext = context
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [weak self] success, _ in
            DispatchQueue.main.async {
                self?.activeContext = nil
                completion(success)
            }
        }
    }

    func cancel() { activeContext?.invalidate(); activeContext = nil }
}
