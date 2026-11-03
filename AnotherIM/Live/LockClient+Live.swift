import AnotherModels
import LocalAuthentication

extension LockClient {
    /// The store's gate in `AppEnvironment`: the system's prompt and the device keys, the PIN where chosen.
    @MainActor
    static func live(_ env: AppEnvironment) -> LockClient {
        LockClient(
            biometry: { deviceBiometry() },
            canAskForThePerson: { env.presence.isAvailable() },
            needsPin: { env.unlockNeedsPin },
            setUp: { pin in await env.setUpStore(pin: pin) },
            unlock: { pin, onSplitting in
                switch await env.unlock(pin: pin, onSplitting: onSplitting) {
                case .opened: .opened
                case .refused(let text): .refused(text)
                case .notPresent(let text): .notPresent(text)
                }
            },
            unlockWithSystem: { onSplitting in await env.unlockWithSystem(onSplitting: onSplitting) },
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

extension LockClient {
    /// A new PIN for the open store, from Settings: `LockModel(mode: .change)`.
    @MainActor
    static func newPin(_ env: AppEnvironment) -> LockClient {
        var client = LockClient.live(env)
        client.setUp = { pin in
            guard let pin else { return nil }
            return await env.setPin(pin)
        }
        return client
    }
}
