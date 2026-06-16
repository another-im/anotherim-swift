import CommonCrypto
import CryptoKit
import Foundation
import Security

enum AccountsStoreError: Error, Equatable {
    case invalidPin
    case invalidPinConfirmation
    case invalidVaultState
    case missingAccountsStore
    case missingAccount(String)
    case invalidKeySize(Int)
    case randomGenerationFailed(OSStatus)
    case keychainReadFailed(OSStatus)
    case keychainWriteFailed(OSStatus)
    case keyDerivationFailed(CCCryptorStatus)
    case unsupportedSchemaVersion(Int32)
    case unsupportedVaultVersion(Int)
}

final class AccountsVault: Sendable {
    enum State: Equatable {
        case needsSetup
        case locked
    }

    private struct Header: Codable {
        static let currentVersion = 1

        let version: Int
        let databaseName: String
        let salt: Data
        let iterations: Int
        let wrappedKey: Data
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

    static func makeDefault() throws -> AccountsVault {
        let fileManager = FileManager.default
        let applicationSupportURL = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        .appendingPathComponent("anotherim", isDirectory: true)
        let rootURL = applicationSupportURL.appendingPathComponent("data", isDirectory: true)

        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try fileManager.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: rootURL.path
        )

        return AccountsVault(
            applicationSupportURL: applicationSupportURL,
            rootURL: rootURL,
            headerURL: rootURL.appendingPathComponent("v")
        )
    }

    func state() -> State {
        FileManager.default.fileExists(atPath: headerURL.path) ? .locked : .needsSetup
    }

    func setup(pin: String, confirmation: String) throws -> AccountsStore {
        guard pin == confirmation else {
            throw AccountsStoreError.invalidPinConfirmation
        }
        guard state() == .needsSetup else {
            throw AccountsStoreError.invalidVaultState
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
            throw AccountsStoreError.invalidVaultState
        }

        let header = try Header(
            version: Header.currentVersion,
            databaseName: Data.randomBytes(count: 18).lowerHexString,
            salt: salt,
            iterations: Self.iterations,
            wrappedKey: wrappedKey
        )
        try writeHeader(header)
        return try openStore(header: header, vaultKey: vaultKey)
    }

    func unlock(pin: String) throws -> AccountsStore {
        let header = try readHeader()

        guard header.version == Header.currentVersion else {
            throw AccountsStoreError.unsupportedVaultVersion(header.version)
        }
        guard let deviceSecret = try loadDeviceSecret() else {
            throw AccountsStoreError.invalidPin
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
            return try openStore(header: header, vaultKey: vaultKey)
        } catch {
            throw AccountsStoreError.invalidPin
        }
    }

    private func openStore(header: Header, vaultKey: Data) throws -> AccountsStore {
        let databaseKey = try makeDatabaseKey(vaultKey: vaultKey)
        let databaseURL = rootURL.appendingPathComponent(header.databaseName)
        return try AccountsStore(databaseURL: databaseURL, key: databaseKey)
    }

    private func readHeader() throws -> Header {
        let data = try Data(contentsOf: headerURL)
        return try JSONDecoder().decode(Header.self, from: data)
    }

    private func writeHeader(_ header: Header) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(header)
        try data.write(to: headerURL, options: [.atomic])
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: headerURL.path
        )
    }

    private func loadOrCreateDeviceSecret() throws -> Data {
        if let secret = try loadDeviceSecret() {
            return secret
        }

        let secret = try Data.randomBytes(count: 32)
        try saveDeviceSecret(secret)
        return secret
    }

    private func loadDeviceSecret() throws -> Data? {
        var query = keychainQuery()
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)

        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw AccountsStoreError.keychainReadFailed(status)
        }

        return item as? Data
    }

    private func saveDeviceSecret(_ secret: Data) throws {
        var query = keychainQuery()
        query[kSecValueData as String] = secret
        #if targetEnvironment(simulator)
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        #else
            query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        #endif

        let status = SecItemAdd(query as CFDictionary, nil)

        guard status == errSecSuccess else {
            throw AccountsStoreError.keychainWriteFailed(status)
        }
    }

    private func keychainQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
    }

    private func makeWrappingKey(
        pin: String,
        deviceSecret: Data,
        salt: Data,
        iterations: Int
    ) throws -> SymmetricKey {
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
            throw AccountsStoreError.keyDerivationFailed(status)
        }

        return SymmetricKey(data: Data(output))
    }

    private func makeDatabaseKey(vaultKey: Data) throws -> Data {
        guard vaultKey.count == 32 else {
            throw AccountsStoreError.invalidKeySize(vaultKey.count)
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
