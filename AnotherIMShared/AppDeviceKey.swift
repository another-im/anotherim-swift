import Foundation
import Security

// MARK: - The device key
/// The 32 bytes this device holds for the backend's keyring
/// (`lib/taco/modules/storage.tcl`): the second factor of the `pin` slot
/// (`storage setPin -pin -deviceKey`, `unlock -pin -deviceKey`) and the whole
/// of the `device` slot (`unlock -key`), which is what a biometric prompt
/// and a VoIP wake in the background open the store with.
///
/// Kept in the Keychain, this device only, readable after the first unlock
/// of the device so a push can reach it before the person has opened the
/// app; shared with the Notification Service Extension through the access
/// group, which never uses it (D6: the extension never runs the backend).
enum AppDeviceKey {
    private static let service = "im.narayana.anotherim.tacky"
    private static let account = "device-key-v1"
    static let size = 32

    /// The key, made on first use.
    static func loadOrCreate() throws -> Data {
        if let existing = try load() {
            return existing
        }
        var bytes = [UInt8](repeating: 0, count: size)
        let status = SecRandomCopyBytes(kSecRandomDefault, size, &bytes)
        guard status == errSecSuccess else {
            throw AppSharedKeychainError.unexpectedStatus(status)
        }
        let key = Data(bytes)
        try AppSharedKeychain.saveData(
            key,
            service: service,
            account: account,
            accessGroup: AppSharedConfiguration.keychainAccessGroup,
            accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        )
        return key
    }

    static func load() throws -> Data? {
        let data = try AppSharedKeychain.loadData(
            service: service,
            account: account,
            accessGroup: AppSharedConfiguration.keychainAccessGroup
        )
        guard let data, data.count == size else { return nil }
        return data
    }

    /// Forget the key: the store's device-bound slots become unopenable,
    /// which is what a reset of the app wants.
    static func reset() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
