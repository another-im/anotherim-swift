import CryptoKit
import Foundation
import LocalAuthentication
import Security

// MARK: - The presence key
/// The second 32 bytes this device holds for the backend's keyring, K2: the
/// whole of the main tier's `device` slot (`storage unlock -mainKey`) and
/// the second factor of its `pin` slot (`-mainDeviceKey`), in the keyring
/// libtacky keeps beside the per-account stores (`data.keys`, the two-tier
/// store of libtacky 1.0.4). `AppDeviceKey` (K1) stays what it was, and
/// opens only the call tier now: accounts.db, the accounts' credentials and
/// the installation settings, which a call answered on the lock screen needs
/// to sign in. Everything else -- the history, the roster, the OMEMO keys,
/// the attachments' keys -- is in the per-account stores, under a key only
/// these bytes and the PIN, or these bytes alone, unwrap.
///
/// Why two keys: K1 has to open without the person (iOS answers a CallKit
/// call on the lock screen without unlocking, and the call arrives over the
/// account's connection), so whoever holds the phone after its first unlock
/// since boot could have code use it. K2 is sealed the same way (ECIES under
/// a P-256 key the Secure Enclave makes and never lets go of) but the
/// enclave's key carries `.userPresence` beside `.privateKeyUsage`: the
/// enclave does the key agreement only inside an authentication the person
/// gave -- Face ID, Touch ID or the iPhone passcode -- and only while the
/// phone is unlocked (`WhenUnlockedThisDeviceOnly`). So no path opens the
/// messages without the person, a background wake included, and not a
/// backup, a copy of the Keychain or another phone either.
///
/// One prompt: the caller evaluates an `LAContext` once (`authenticate`) and
/// passes it in; the enclave takes that context as its authentication
/// (`authenticationContext`), so the person sees the system sheet once, for
/// the PIN screen's unlock and the key together. A context this type has not
/// seen evaluated is refused before the enclave is asked, so the enclave
/// never puts up a second, blocking sheet of its own.
///
/// Where there is no Secure Enclave (the simulator) the key is a software
/// one under the same Keychain class, the context's evaluation is the whole
/// of the check, and `isHardwareBacked` is false: Settings says so. A phone
/// with no passcode cannot ask for the person at all (`isAvailable` false):
/// the store then stays one tier, as before 1.0.4, until a passcode is set.
///
/// A new Face ID or fingerprint does not invalidate the key (`.userPresence`,
/// not `.biometryCurrentSet`): iOS has no recovery phrase to fall back on,
/// so losing K2 would lose the messages; "Forgot PIN?" is the way out then.
@MainActor
enum AppPresenceKey {
    static let size = 32

    private static let service = AppSharedKeychain.storeKeyService
    private static let keyAccount = "presence-key-v1.key"
    private static let sealedAccount = "presence-key-v1.sealed"
    private static let label = Data("another.im presence key v1".utf8)
    private static let publicKeyLength = 65

    /// The contexts `authenticate` saw evaluated, held weakly: a context
    /// dies with the unlock that made it.
    private static let evaluated = NSHashTable<LAContext>.weakObjects()

    enum KeyError: Error, Equatable {
        case keychain(OSStatus)
        /// The context was not evaluated here: nobody has been asked.
        case notAuthenticated
        /// The sealed key is there but did not open: the enclave refused
        /// the context, or the phone is locked. Never answered by making a
        /// new key, which would lock the messages out.
        case unavailable(String)
        case malformed
    }

    /// Whether the key is the Secure Enclave's on this device. (Xcode 27's
    /// simulators on Apple silicon have one, so it is true there too.)
    static var isHardwareBacked: Bool {
        #if DEBUG
            if softwareKeyForTests { return false }
        #endif
        return SecureEnclave.isAvailable
    }

    #if DEBUG
        /// The software path on a simulator that has an enclave: the
        /// enclave's `.userPresence` key wants a person a simulator cannot
        /// be (it has no passcode to give), so a simulator run would stop
        /// at the PIN screen. Set, the key is a software one, `isAvailable`
        /// is true and `authenticate` asks nobody. On by default in a Debug
        /// simulator build, unless launched with `-SystemPresenceKey` (to
        /// try the real sheet); XCTest sets it too. Off by default on a device,
        /// and a Release build has no such switch at all.
        static var softwareKeyForTests = simulatorDefault

        private static var simulatorDefault: Bool {
            #if targetEnvironment(simulator)
                return !ProcessInfo.processInfo.arguments.contains("-SystemPresenceKey")
            #else
                return false
            #endif
        }
    #endif

    /// Whether this device can ask for the person at all: a passcode is set
    /// (`.deviceOwnerAuthentication`, which Face ID, Touch ID and the
    /// passcode answer). False on a phone without a passcode, and on a
    /// simulator with no enrolled Face ID.
    static var isAvailable: Bool {
        #if DEBUG
            if softwareKeyForTests { return true }
        #endif
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    /// Ask the person: the one prompt of an unlock. `policy` is
    /// `.deviceOwnerAuthentication` for the PIN screen (Face ID or Touch ID
    /// with the passcode as fallback) and
    /// `.deviceOwnerAuthenticationWithBiometrics` for the biometric button.
    /// Throws the system's `LAError` when the person cancels or fails.
    static func authenticate(_ context: LAContext, policy: LAPolicy = .deviceOwnerAuthentication, reason: String) async throws {
        #if DEBUG
            if softwareKeyForTests {
                vouch(for: context)
                return
            }
        #endif
        let granted = try await context.evaluatePolicy(policy, localizedReason: reason)
        guard granted else { throw KeyError.notAuthenticated }
        vouch(for: context)
    }

    /// Mark a context as evaluated without a prompt: `authenticate`'s last
    /// step, and the tests' way past a simulator that cannot prompt.
    static func vouch(for context: LAContext) {
        evaluated.add(context)
    }

    /// The key, made on first use; `context` must have been evaluated.
    static func loadOrCreate(context: LAContext) throws -> Data {
        if let existing = try load(context: context) {
            return existing
        }
        var bytes = [UInt8](repeating: 0, count: size)
        let status = SecRandomCopyBytes(kSecRandomDefault, size, &bytes)
        guard status == errSecSuccess else {
            throw AppSharedKeychainError.randomFailed(status)
        }
        let key = Data(bytes)
        try seal(key, context: context)
        // Opened once before it is handed out: a key the enclave would not
        // open later with this kind of context must never become the only
        // way into the messages.
        guard let sealed = try read(sealedAccount), try open(sealed, context: context) == key else {
            reset()
            throw KeyError.unavailable("the new presence key did not open")
        }
        return key
    }

    /// The key, or nil when this device has none; `context` must have been
    /// evaluated (`authenticate`).
    static func load(context: LAContext) throws -> Data? {
        guard evaluated.contains(context) else { throw KeyError.notAuthenticated }
        guard let sealed = try read(sealedAccount) else { return nil }
        return try open(sealed, context: context)
    }

    /// Forget the key: the main tier's slots become unopenable, which is
    /// what a reset of the app wants.
    static func reset() {
        delete(keyAccount)
        delete(sealedAccount)
    }

    // MARK: Sealing (AppDeviceKey's ECIES, under a key that needs the person)

    private static func seal(_ secret: Data, context: LAContext) throws {
        guard evaluated.contains(context) else { throw KeyError.notAuthenticated }
        let publicKey: P256.KeyAgreement.PublicKey
        let handle: Data
        if isHardwareBacked {
            var error: Unmanaged<CFError>?
            guard let control = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .userPresence], &error
            ) else {
                throw KeyError.unavailable(error?.takeRetainedValue().localizedDescription ?? "access control")
            }
            let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(
                compactRepresentable: false, accessControl: control, authenticationContext: context
            )
            publicKey = key.publicKey
            handle = key.dataRepresentation
        } else {
            let key = P256.KeyAgreement.PrivateKey(compactRepresentable: false)
            publicKey = key.publicKey
            handle = key.rawRepresentation
        }
        let ephemeral = P256.KeyAgreement.PrivateKey(compactRepresentable: false)
        let ephemeralPublic = ephemeral.publicKey.x963Representation
        let shared = try ephemeral.sharedSecretFromKeyAgreement(with: publicKey)
        guard let combined = try AES.GCM.seal(secret, using: wrappingKey(shared, ephemeralPublic: ephemeralPublic)).combined else {
            throw KeyError.malformed
        }
        try write(handle, account: keyAccount)
        try write(ephemeralPublic + combined, account: sealedAccount)
    }

    private static func open(_ sealed: Data, context: LAContext) throws -> Data {
        guard sealed.count > publicKeyLength + 28, let handle = try read(keyAccount) else { throw KeyError.malformed }
        let ephemeralPublic = Data(sealed.prefix(publicKeyLength))
        let peer = try P256.KeyAgreement.PublicKey(x963Representation: ephemeralPublic)
        let shared: SharedSecret
        do {
            if isHardwareBacked {
                // The enclave checks the context against `.userPresence`.
                shared = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: handle, authenticationContext: context)
                    .sharedSecretFromKeyAgreement(with: peer)
            } else {
                shared = try P256.KeyAgreement.PrivateKey(rawRepresentation: handle).sharedSecretFromKeyAgreement(with: peer)
            }
        } catch {
            throw KeyError.unavailable(error.localizedDescription)
        }
        let box = try AES.GCM.SealedBox(combined: sealed.dropFirst(publicKeyLength))
        let key = try AES.GCM.open(box, using: wrappingKey(shared, ephemeralPublic: ephemeralPublic))
        guard key.count == size else { throw KeyError.malformed }
        return key
    }

    private static func wrappingKey(_ shared: SharedSecret, ephemeralPublic: Data) -> SymmetricKey {
        shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: label, sharedInfo: ephemeralPublic, outputByteCount: 32)
    }

    // MARK: Keychain (this app only, this device only, while unlocked)

    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
            kSecUseDataProtectionKeychain as String: true
        ]
    }

    private static func read(_ account: String) throws -> Data? {
        var request = query(account)
        request[kSecReturnData as String] = kCFBooleanTrue
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeyError.keychain(status) }
        return item as? Data
    }

    private static func write(_ data: Data, account: String) throws {
        delete(account)
        var request = query(account)
        request[kSecValueData as String] = data
        request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(request as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeyError.keychain(status) }
    }

    private static func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}

// MARK: - The environment's seam
/// K2 as `AppEnvironment` asks for it: `AppPresenceKey` (`.system`), or a
/// test's bytes in memory, since a simulator under XCTest cannot put up the
/// system sheet.
@MainActor
struct PresenceKeys {
    var isAvailable: @MainActor () -> Bool
    var isHardwareBacked: @MainActor () -> Bool
    var authenticate: @MainActor (LAContext, LAPolicy, String) async throws -> Void
    var load: @MainActor (LAContext) throws -> Data?
    var loadOrCreate: @MainActor (LAContext) throws -> Data
    var reset: @MainActor () -> Void

    static let system = PresenceKeys(
        isAvailable: { AppPresenceKey.isAvailable },
        isHardwareBacked: { AppPresenceKey.isHardwareBacked },
        authenticate: { context, policy, reason in
            try await AppPresenceKey.authenticate(context, policy: policy, reason: reason)
        },
        load: { try AppPresenceKey.load(context: $0) },
        loadOrCreate: { try AppPresenceKey.loadOrCreate(context: $0) },
        reset: { AppPresenceKey.reset() }
    )
}
