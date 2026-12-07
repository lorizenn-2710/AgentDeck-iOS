import Foundation
import LocalAuthentication
import Combine

@MainActor
final class BiometricLockService: ObservableObject {
    @Published var isLocked: Bool = false
    @Published var lastError: String?
    @Published private(set) var isAuthenticating = false

    var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "deckBiometricLock") }
        set {
            UserDefaults.standard.set(newValue, forKey: "deckBiometricLock")
            objectWillChange.send()
        }
    }

    init() {
        if isEnabled {
            isLocked = true
        }
    }

    func enable() async {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            lastError = error?.localizedDescription ?? "Set a device passcode to enable Vault Lock."
            return
        }
        isEnabled = true
        lastError = nil
    }

    func lockIfEnabled() {
        if isEnabled {
            isLocked = true
        }
    }

    func authenticate() async {
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            lastError = error?.localizedDescription ?? "Device authentication unavailable."
            return
        }

        do {
            let ok = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Unlock AgentDeck Workspace & Vault"
            )
            if ok {
                isLocked = false
                lastError = nil
            }
        } catch {
            lastError = error.localizedDescription
        }
    }
}
