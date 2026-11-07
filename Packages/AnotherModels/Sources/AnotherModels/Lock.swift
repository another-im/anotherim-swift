/// What the system's prompt will ask with: Face ID, Touch ID or Optic ID,
/// or nil for the passcode (or the Mac's password) alone.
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

/// The store's gate, as the lock screen needs it. The device's own lock --
/// Face ID, Touch ID, the passcode, the Mac's password -- opens the app; a
/// PIN of the app's own is an extra the person may turn on in Settings,
/// and the only lock of a device that has no passcode. `onSplitting` is
/// called when a store from before the two tiers is split during the
/// unlock, which takes a moment.
public struct LockClient: Sendable {
    /// What the system's prompt asks with; nil for the passcode alone.
    public var biometry: @MainActor @Sendable () -> Biometry?
    /// Whether the device can ask for its owner at all (a passcode is set).
    public var canAskForThePerson: @MainActor @Sendable () -> Bool
    /// Whether unlocking takes the app's PIN too.
    public var needsPin: @MainActor @Sendable () -> Bool
    /// Encrypt the new store: under the device's keys, and the PIN too when
    /// one is given; or, from Settings, set or change the PIN of an open
    /// store. The error text, or nil.
    public var setUp: @MainActor @Sendable (_ pin: String?) async -> String?
    public var unlock: @MainActor @Sendable (_ pin: String, _ onSplitting: @escaping @MainActor @Sendable () -> Void) async -> PinUnlockOutcome
    /// The system's prompt, then the device's keys. Nil when opened, empty
    /// when the person cancelled, else the error text.
    public var unlockWithSystem: @MainActor @Sendable (_ onSplitting: @escaping @MainActor @Sendable () -> Void) async -> String?
    /// "Forgot PIN?": the store and every account here go; the error text, or nil.
    public var reset: @MainActor @Sendable () async -> String?

    public init(
        biometry: @escaping @MainActor @Sendable () -> Biometry?,
        canAskForThePerson: @escaping @MainActor @Sendable () -> Bool,
        needsPin: @escaping @MainActor @Sendable () -> Bool,
        setUp: @escaping @MainActor @Sendable (String?) async -> String?,
        unlock: @escaping @MainActor @Sendable (String, @escaping @MainActor @Sendable () -> Void) async -> PinUnlockOutcome,
        unlockWithSystem: @escaping @MainActor @Sendable (@escaping @MainActor @Sendable () -> Void) async -> String?,
        reset: @escaping @MainActor @Sendable () async -> String?
    ) {
        (self.biometry, self.canAskForThePerson, self.needsPin) = (biometry, canAskForThePerson, needsPin)
        (self.setUp, self.unlock, self.unlockWithSystem, self.reset) = (setUp, unlock, unlockWithSystem, reset)
    }
}
