import AnotherModels
import LocalAuthentication

extension LockClient {
    /// The store's gate in `AppEnvironment` (the PIN, the device keys, Face ID).
    @MainActor
    static func live(_ env: AppEnvironment) -> LockClient {
        LockClient(
            biometry: { env.canUnlockWithBiometrics ? deviceBiometry() : nil },
            setUp: { pin in await env.setupPin(pin) },
            unlock: { pin, onSplitting in
                switch await env.unlock(pin: pin, onSplitting: onSplitting) {
                case .opened: .opened
                case .refused(let text): .refused(text)
                case .notPresent(let text): .notPresent(text)
                }
            },
            unlockWithBiometry: { onSplitting in await env.unlockWithBiometrics(onSplitting: onSplitting) },
            reset: { await env.resetStore() }
        )
    }
}

/// Face ID, Touch ID or Optic ID, when the device has it set up and lets this app use it.
func deviceBiometry() -> Biometry? {
    let context = LAContext()
    guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return nil }
    switch context.biometryType {
    case .faceID: return .faceID
    case .touchID: return .touchID
    case .opticID: return .opticID
    default: return nil
    }
}
