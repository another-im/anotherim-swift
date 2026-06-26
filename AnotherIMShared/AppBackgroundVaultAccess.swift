import Foundation
import Security

// MARK: - Background vault access

enum AppBackgroundVaultAccess {
    private static let service = "im.narayana.anotherim.vault.background"
    private static let account = "background-vault-key-v1"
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

    static func probe() -> AppBackgroundVaultProbe {
        let applicationSupportURL = try? AppSharedPaths.applicationSupportURL()
        let rootURL = applicationSupportURL.flatMap { try? AppSharedPaths.dataRootURL(applicationSupportURL: $0) }
        let headerURL = rootURL.map { AppSharedPaths.vaultHeaderURL(rootURL: $0) }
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
