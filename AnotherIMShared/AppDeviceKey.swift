import CryptoKit
import Foundation
import Security

// MARK: - The device key
/// The 32 bytes this device holds for the backend's keyring
/// (tacky-keyring): the second factor of the `pin` slot
/// (`storage set_pin -pin -deviceKey`, `unlock -pin -deviceKey`) and the whole
/// of the `device` slot (`unlock -key`), which Face ID / Touch ID and a call
/// answered on the lock screen open the store with.
///
/// The bytes are sealed under a P-256 key the Secure Enclave makes and never
/// lets go of: the Keychain keeps the enclave's handle to that key and the
/// sealed bytes (ECIES: an ephemeral key, ECDH, HKDF-SHA256, AES-GCM), and
/// only this device's enclave can open them -- not a backup, not a copy of
/// the Keychain, not another phone. The enclave uses the key once the phone
/// has been unlocked after boot, without the person, because answering a
/// call on the lock screen needs the store (the call arrives over the
/// account's connection) and iOS answers without unlocking. Where there is
/// no Secure Enclave (the simulator) the key is a software one under the
/// same Keychain class.
///
/// What that means for the PIN: the `device` slot opens the store with this
/// key alone, so the PIN protects the store from someone at the lock screen
/// and the enclave from anyone with the files; Face ID is a gate in the UI
/// over the same key.
///
/// Since libtacky 1.0.4 split the store in two tiers this key, K1, opens
/// the call tier only: accounts.db, which the lock screen's call needs. The
/// messages -- every account's own store -- are under a second keyring that
/// only `AppPresenceKey` (K2, an enclave key that needs Face ID, Touch ID or
/// the passcode) opens, with the PIN or alone; what is said above of the
/// `device` slot opening the store with this key alone is now true of
/// accounts.db alone. K1 itself is unchanged, so the call tier's slots are.
///
/// Until 2026-10-10 the bytes were a plain Keychain item (`device-key-v1`);
/// `load` moves one it finds into the enclave, the same bytes, so the
/// keyring's slots stay as they are, and drops it once the sealed copy has
/// been opened again.
enum AppDeviceKey {
    static let size = 32

    private static let service = AppSharedKeychain.storeKeyService
    private static let legacyAccount = "device-key-v1"
    private static let keyAccount = "device-key-v2.key"
    private static let sealedAccount = "device-key-v2.sealed"
    private static let label = Data("another.im device key v2".utf8)
    private static let publicKeyLength = 65

    enum KeyError: Error, Equatable {
        case keychain(OSStatus)
        /// The sealed key is there but did not open: the phone has not been
        /// unlocked since boot, or the enclave refused. Never answered by
        /// making a new key, which would lock the store out.
        case unavailable(String)
        case malformed
    }

    /// Whether the key is the Secure Enclave's on this device.
    static var isHardwareBacked: Bool {
        SecureEnclave.isAvailable
    }

    /// The key, made on first use.
    static func loadOrCreate() throws -> Data {
        if let existing = try load() {
            return existing
        }
        var bytes = [UInt8](repeating: 0, count: size)
        let status = SecRandomCopyBytes(kSecRandomDefault, size, &bytes)
        guard status == errSecSuccess else {
            throw AppSharedKeychainError.randomFailed(status)
        }
        let key = Data(bytes)
        try seal(key)
        return key
    }

    /// The key, or nil when this device has none.
    static func load() throws -> Data? {
        if let sealed = try read(sealedAccount) {
            return try open(sealed)
        }
        guard let legacy = try AppSharedKeychain.loadData(
            service: service,
            account: legacyAccount,
            accessGroup: AppSharedConfiguration.keychainAccessGroup
        ), legacy.count == size else { return nil }
        // Into the enclave; the plain item goes only once the sealed copy
        // opens to the same bytes. Until then the plain one keeps working.
        var moved = false
        do {
            try seal(legacy)
            if let sealed = try read(sealedAccount) { moved = try open(sealed) == legacy }
        } catch {
            moved = false
        }
        if moved {
            deleteLegacy()
        } else {
            delete(keyAccount)
            delete(sealedAccount)
        }
        return legacy
    }

    /// Forget the key: the store's device-bound slots become unopenable,
    /// which is what a reset of the app wants.
    static func reset() {
        delete(keyAccount)
        delete(sealedAccount)
        deleteLegacy()
    }

    // MARK: Sealing

    private static func seal(_ secret: Data) throws {
        let publicKey: P256.KeyAgreement.PublicKey
        let handle: Data
        if isHardwareBacked {
            var error: Unmanaged<CFError>?
            guard let control = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, &error
            ) else {
                throw KeyError.unavailable(error?.takeRetainedValue().localizedDescription ?? "access control")
            }
            let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(compactRepresentable: false, accessControl: control)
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

    private static func open(_ sealed: Data) throws -> Data {
        guard sealed.count > publicKeyLength + 28, let handle = try read(keyAccount) else { throw KeyError.malformed }
        let ephemeralPublic = Data(sealed.prefix(publicKeyLength))
        let peer = try P256.KeyAgreement.PublicKey(x963Representation: ephemeralPublic)
        let shared: SharedSecret
        do {
            if isHardwareBacked {
                shared = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: handle)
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

    // MARK: Keychain (this app only, this device only)

    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
            kSecUseDataProtectionKeychain as String: AppSharedKeychain.usesDataProtection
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
        request[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(request as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeyError.keychain(status) }
    }

    private static func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }

    private static func deleteLegacy() {
        var legacy = query(legacyAccount)
        legacy.removeValue(forKey: kSecUseDataProtectionKeychain as String)
        if let group = AppSharedConfiguration.keychainAccessGroup {
            legacy[kSecAttrAccessGroup as String] = group
        }
        SecItemDelete(legacy as CFDictionary)
    }
}
