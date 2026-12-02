import Foundation
import LocalAuthentication

/// The person behind an unlock: the one prompt (Face ID, Touch ID or the passcode), and K2, the key their
/// presence releases (`AppPresenceKey`).
@MainActor
struct PersonCheck {
    /// The person did not confirm, with the words to show: none when they cancelled.
    struct Declined: Error {
        let text: String
    }

    let presence: PresenceKeys
    let logger: AppLogger

    /// The sheet's line for the one prompt of an unlock or of the PIN setup.
    static var reason: String {
        String(localized: "PinCode.biometrics.reason", defaultValue: "Unlock another.im")
    }

    /// The one prompt of a person's unlock.
    func ask(_ context: LAContext) async throws {
        do {
            try await presence.authenticate(context, .deviceOwnerAuthentication, Self.reason)
        } catch {
            if let refusal = error as? LAError {
                switch refusal.code {
                case .userCancel, .systemCancel, .appCancel, .userFallback:
                    throw Declined(text: "")

                case .passcodeNotSet:
                    throw Declined(text: String(
                        localized: "DeviceLock.presence.noPasscode",
                        defaultValue: "Turn on the iPhone passcode in Settings"
                    ))

                default:
                    break
                }
            }
            logger.log("[storage]", .warn, "the person was not confirmed", ["error": error.localizedDescription])
            throw Declined(text: String(
                localized: "PinCode.presence.failed",
                defaultValue: "Couldn’t confirm it’s you"
            ))
        }
    }

    /// A yes or no from the person, for a step that is not an unlock; a device that cannot ask says no.
    func confirm(_ reason: String) async -> Bool {
        do {
            try await presence.authenticate(LAContext(), .deviceOwnerAuthentication, reason)
            return true
        } catch {
            return false
        }
    }

    /// K2 from a context the person evaluated. A split store needs it: a key that is gone (or that the
    /// enclave will not open) is said so, and is not a PIN miss. An unsplit store gets one made, for the
    /// split that follows the unlock -- unless the phone cannot ask for the person (no passcode) or the
    /// enclave would not make one: nil then, logged, and the store stays one tier as before.
    func key(_ context: LAContext, split: Bool) throws -> Data? {
        if split {
            let key: Data?
            do {
                key = try presence.load(context)
            } catch {
                logger.log("[storage]", .error, "the presence key did not open", ["error": error.localizedDescription])
                key = nil
            }
            guard let key else {
                throw Declined(text: String(
                    localized: "DeviceLock.presence.missing",
                    defaultValue: "Couldn’t open your messages. “Can’t unlock?” starts over"
                ))
            }
            return key
        }
        guard presence.isAvailable() else { return nil }
        do {
            return try presence.loadOrCreate(context)
        } catch {
            logger.log("[storage]", .error, "no presence key: the store stays one tier", ["error": error.localizedDescription])
            return nil
        }
    }
}
