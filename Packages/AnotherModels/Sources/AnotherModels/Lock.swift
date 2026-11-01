import Foundation

/// What the device offers to unlock with besides the PIN, when the store's
/// device slot opens everything.
public enum Biometry: Sendable {
    case faceID, touchID, opticID
}

/// What a PIN unlock came to.
public enum PinUnlockOutcome: Equatable, Sendable {
    case opened
    /// The backend refused, in its words: a miss, which counts.
    case refused(String)
    /// Face ID, Touch ID or the passcode did not confirm the person: not a
    /// miss. Empty when the person cancelled the sheet.
    case notPresent(String)
}

/// The store's gate, as the lock screen needs it. `onSplitting` is called
/// when a store from before the two tiers is split during the unlock,
/// which takes a moment.
public struct LockClient: Sendable {
    /// Nil when only the PIN opens the store here.
    public var biometry: @MainActor @Sendable () -> Biometry?
    /// Encrypt the store under a new PIN; the error text, or nil.
    public var setUp: @MainActor @Sendable (_ pin: String) async -> String?
    public var unlock: @MainActor @Sendable (_ pin: String, _ onSplitting: @escaping @MainActor @Sendable () -> Void) async -> PinUnlockOutcome
    /// Nil when opened, empty when the person cancelled, else the error text.
    public var unlockWithBiometry: @MainActor @Sendable (_ onSplitting: @escaping @MainActor @Sendable () -> Void) async -> String?
    /// "Forgot PIN?": the store and every account here go; the error text, or nil.
    public var reset: @MainActor @Sendable () async -> String?

    public init(
        biometry: @escaping @MainActor @Sendable () -> Biometry?,
        setUp: @escaping @MainActor @Sendable (String) async -> String?,
        unlock: @escaping @MainActor @Sendable (String, @escaping @MainActor @Sendable () -> Void) async -> PinUnlockOutcome,
        unlockWithBiometry: @escaping @MainActor @Sendable (@escaping @MainActor @Sendable () -> Void) async -> String?,
        reset: @escaping @MainActor @Sendable () async -> String?
    ) {
        (self.biometry, self.setUp, self.unlock, self.unlockWithBiometry, self.reset) = (biometry, setUp, unlock, unlockWithBiometry, reset)
    }
}
