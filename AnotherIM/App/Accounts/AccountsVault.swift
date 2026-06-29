import CommonCrypto
import CryptoKit
import Foundation
import Security

// MARK: - Vault errors
enum AccountsVaultError: Error, Equatable {
    case invalidPin
    case invalidVaultState
    case invalidKeySize(Int)
    case randomGenerationFailed(OSStatus)
    case keychainReadFailed(OSStatus)
    case keychainWriteFailed(OSStatus)
    case backgroundUnlockUnavailable
    case keyDerivationFailed(CCCryptorStatus)
    case unsupportedVaultVersion(Int)
}

// MARK: - Vault
final class AccountsVault: Sendable {
    enum State: Equatable {
        case needsSetup
        case locked
    }

    private static let keychainService = "im.narayana.anotherim.vault"
    private static let keychainAccount = "device-secret-v1"
    private static let iterations = 600_000

    let applicationSupportURL: URL
    private let headerURL: URL
    private let rootURL: URL

    init(applicationSupportURL: URL, rootURL: URL, headerURL: URL) {
        self.applicationSupportURL = applicationSupportURL
        self.rootURL = rootURL
        self.headerURL = headerURL
    }

    func state() -> State {
        FileManager.default.fileExists(atPath: headerURL.path) ? .locked : .needsSetup
    }
}

// MARK: - Unlocking
extension AccountsVault {
    func unlock(pin: String) throws -> AccountsStore {
        let header = try readHeader()

        guard header.version == Header.currentVersion else {
            throw AccountsVaultError.unsupportedVaultVersion(header.version)
        }
        guard let deviceSecret = try loadDeviceSecret() else {
            throw AccountsVaultError.invalidPin
        }

        let wrappingKey = try makeWrappingKey(
            pin: pin,
            deviceSecret: deviceSecret,
            salt: header.salt,
            iterations: header.iterations
        )
        let sealedBox = try AES.GCM.SealedBox(combined: header.wrappedKey)

        do {
            let vaultKey = try AES.GCM.open(sealedBox, using: wrappingKey)
            try? saveBackgroundVaultKey(vaultKey)
            return try openStore(header: header, vaultKey: vaultKey)
        } catch {
            throw AccountsVaultError.invalidPin
        }
    }

    private func openStore(header: Header, vaultKey: Data) throws -> AccountsStore {
        let databaseKey = try makeDatabaseKey(vaultKey: vaultKey)
        let databaseURL = rootURL.appendingPathComponent(header.databaseName)
        return try AccountsStore(databaseURL: databaseURL, key: databaseKey)
    }
}

// MARK: - Initialization
extension AccountsVault {
    static func makeDefault() throws -> AccountsVault {
        let applicationSupportURL = try AppSharedPaths.applicationSupportURL()
        try AppSharedPaths.migrateLegacyApplicationSupportIfNeeded(to: applicationSupportURL)
        let rootURL = try AppSharedPaths.dataRootURL(applicationSupportURL: applicationSupportURL)

        return AccountsVault(
            applicationSupportURL: applicationSupportURL,
            rootURL: rootURL,
            headerURL: AppSharedPaths.vaultHeaderURL(rootURL: rootURL)
        )
    }

    func setup(pin: String) throws -> AccountsStore {
        guard state() == .needsSetup else {
            throw AccountsVaultError.invalidVaultState
        }

        let vaultKey = try Data.randomBytes(count: 32)
        let salt = try Data.randomBytes(count: 32)
        let deviceSecret = try loadOrCreateDeviceSecret()
        let wrappingKey = try makeWrappingKey(
            pin: pin,
            deviceSecret: deviceSecret,
            salt: salt,
            iterations: Self.iterations
        )
        let sealedBox = try AES.GCM.seal(vaultKey, using: wrappingKey)

        guard let wrappedKey = sealedBox.combined else {
            throw AccountsVaultError.invalidVaultState
        }

        let header = try Header(
            version: Header.currentVersion,
            databaseName: Data.randomBytes(count: 18).lowerHexString,
            salt: salt,
            iterations: Self.iterations,
            wrappedKey: wrappedKey
        )
        try writeHeader(header)
        try? saveBackgroundVaultKey(vaultKey)
        return try openStore(header: header, vaultKey: vaultKey)
    }
}

// MARK: - Background unlock
extension AccountsVault {
    func unlockForBackground() throws -> AccountsStore {
        let header = try readHeader()

        guard header.version == Header.currentVersion else {
            throw AccountsVaultError.unsupportedVaultVersion(header.version)
        }
        guard let vaultKey = try loadBackgroundVaultKey() else {
            throw AccountsVaultError.backgroundUnlockUnavailable
        }

        return try openStore(header: header, vaultKey: vaultKey)
    }

    func backgroundAccountsCount() async throws -> Int {
        let store = try unlockForBackground()
        return try await store.accountsCount()
    }

    func backgroundVaultProbe() -> AppBackgroundVaultProbe {
        AppBackgroundVaultAccess.probe()
    }

    private func loadBackgroundVaultKey() throws -> Data? {
        do {
            return try AppBackgroundVaultAccess.loadVaultKey()
        } catch let error as AppSharedKeychainError {
            throw accountsVaultError(from: error)
        }
    }

    private func saveBackgroundVaultKey(_ vaultKey: Data) throws {
        do {
            try AppBackgroundVaultAccess.saveVaultKey(vaultKey)
        } catch let error as AppSharedKeychainError {
            throw accountsVaultError(from: error)
        }
    }
}

// MARK: - Header
private extension AccountsVault {
    struct Header: Codable {
        static let currentVersion = 1

        let version: Int
        let databaseName: String
        let salt: Data
        let iterations: Int
        let wrappedKey: Data
    }

    func readHeader() throws -> Header {
        let data = try Data(contentsOf: headerURL)
        return try JSONDecoder().decode(Header.self, from: data)
    }

    func writeHeader(_ header: Header) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(header)
        try data.write(to: headerURL, options: [.atomic])
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: headerURL.path
        )
    }
}

// MARK: - Device secret
private extension AccountsVault {
    func loadOrCreateDeviceSecret() throws -> Data {
        if let secret = try loadDeviceSecret() {
            return secret
        }

        let secret = try Data.randomBytes(count: 32)
        try saveDeviceSecret(secret)
        return secret
    }

    func loadDeviceSecret() throws -> Data? {
        do {
            return try AppSharedKeychain.loadData(
                service: Self.keychainService,
                account: Self.keychainAccount
            )
        } catch let error as AppSharedKeychainError {
            throw accountsVaultError(from: error)
        }
    }

    func saveDeviceSecret(_ secret: Data) throws {
        do {
            try AppSharedKeychain.saveData(
                secret,
                service: Self.keychainService,
                account: Self.keychainAccount,
                accessibility: deviceSecretAccessibility
            )
        } catch let error as AppSharedKeychainError {
            throw accountsVaultError(from: error)
        }
    }

    var deviceSecretAccessibility: CFString {
        #if targetEnvironment(simulator)
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        #else
            kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        #endif
    }

    func accountsVaultError(from error: AppSharedKeychainError) -> AccountsVaultError {
        switch error {
        case .readFailed(let status):
            .keychainReadFailed(status)
            
        case .writeFailed(let status):
            .keychainWriteFailed(status)
        }
    }
}

// MARK: - Keys
private extension AccountsVault {
    private func makeWrappingKey(pin: String, deviceSecret: Data, salt: Data, iterations: Int) throws -> SymmetricKey {
        var input = Data(pin.utf8)
        input.append(deviceSecret)
        var output = [UInt8](repeating: 0, count: 32)
        let status = input.withUnsafeBytes { inputBuffer in
            salt.withUnsafeBytes { saltBuffer in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    inputBuffer.baseAddress?.assumingMemoryBound(to: Int8.self),
                    input.count,
                    saltBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self),
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    UInt32(iterations),
                    &output,
                    output.count
                )
            }
        }
        guard status == kCCSuccess else {
            throw AccountsVaultError.keyDerivationFailed(status)
        }
        return SymmetricKey(data: Data(output))
    }

    private func makeDatabaseKey(vaultKey: Data) throws -> Data {
        guard vaultKey.count == 32 else {
            throw AccountsVaultError.invalidKeySize(vaultKey.count)
        }

        let key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: vaultKey),
            salt: Data("accounts-store-v1".utf8),
            info: Data("sqlcipher".utf8),
            outputByteCount: 32
        )

        return key.withUnsafeBytes { Data($0) }
    }
}
