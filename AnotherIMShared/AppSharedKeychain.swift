import Foundation
import Security

// MARK: - Shared keychain

enum AppSharedKeychain {
    static func loadData(
        service: String,
        account: String,
        accessGroup: String? = nil
    ) throws -> Data? {
        var query = itemQuery(service: service, account: account, accessGroup: accessGroup)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)

        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw AppSharedKeychainError.readFailed(status)
        }

        return item as? Data
    }

    static func saveData(
        _ data: Data,
        service: String,
        account: String,
        accessGroup: String? = nil,
        accessibility: CFString
    ) throws {
        var query = itemQuery(service: service, account: account, accessGroup: accessGroup)
        let attributes: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)

        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw AppSharedKeychainError.writeFailed(updateStatus)
        }

        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = accessibility

        let addStatus = SecItemAdd(query as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw AppSharedKeychainError.writeFailed(addStatus)
        }
    }

    private static func itemQuery(
        service: String,
        account: String,
        accessGroup: String?
    ) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]

        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }

        return query
    }
}

// MARK: - Errors

enum AppSharedKeychainError: Error, Equatable {
    case readFailed(OSStatus)
    case writeFailed(OSStatus)
}
