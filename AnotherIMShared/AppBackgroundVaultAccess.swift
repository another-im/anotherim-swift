import Foundation
import Security

// MARK: - Background vault access

enum AppBackgroundVaultAccess {
    private static let service = "im.narayana.anotherim.vault.background"
    private static let account = "background-vault-key-v2"
    private static let obsoleteAccount = "background-vault-key-v1"
    static let expectedVaultKeySize = 32

    static func loadVaultKey() throws -> Data? {
        try AppSharedKeychain.loadData(
            service: service,
            account: account,
            accessGroup: AppSharedConfiguration.keychainAccessGroup
        )
    }

    static func saveVaultKey(_ vaultKey: Data) throws {
        try AppSharedKeychain.saveData(
            vaultKey,
            service: service,
            account: account,
            accessGroup: AppSharedConfiguration.keychainAccessGroup,
            accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        )
    }

    static func reset() {
        delete(account: account)
        delete(account: obsoleteAccount)
    }

    static func probe() -> AppBackgroundVaultProbe {
        let applicationSupportURL = try? AppSharedPaths.applicationSupportURL()
        let headerURL = applicationSupportURL.map {
            AppSharedPaths.vaultHeaderURL(applicationSupportURL: $0)
        }
        let hasHeader = headerURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let backgroundVaultKey = try? loadVaultKey()

        return AppBackgroundVaultProbe(
            hasHeader: hasHeader,
            hasBackgroundVaultKey: backgroundVaultKey != nil,
            backgroundVaultKeySize: backgroundVaultKey?.count
        )
    }

    static func isValidVaultKey(_ vaultKey: Data) -> Bool {
        vaultKey.count == expectedVaultKeySize
    }

    private static func delete(account: String) {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if let accessGroup = AppSharedConfiguration.keychainAccessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - Probe

struct AppBackgroundVaultProbe: Sendable {
    let hasHeader: Bool
    let hasBackgroundVaultKey: Bool
    let backgroundVaultKeySize: Int?

    var isReadyForBackgroundUnlock: Bool {
        hasHeader
            && hasBackgroundVaultKey
            && backgroundVaultKeySize == AppBackgroundVaultAccess.expectedVaultKeySize
    }
}
