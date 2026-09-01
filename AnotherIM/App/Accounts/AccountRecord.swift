import Foundation

enum AccountManagementError: Error, Equatable, LocalizedError {
    case alreadyExists(BareJID)
    case unavailable(BareJID)

    var errorDescription: String? {
        switch self {
        case .alreadyExists:
            return String(localized: .settingsAccountsErrorAlreadyExists)

        case .unavailable:
            return String(localized: .settingsAccountsErrorUnavailable)
        }
    }
}

enum AccountsAvailability: Equatable {
    case noAccounts
    case allDisabled
    case someEnabled

    init(accounts: [AccountRecord]) {
        if accounts.isEmpty {
            self = .noAccounts
        } else if accounts.contains(where: \.enabled) {
            self = .someEnabled
        } else {
            self = .allDisabled
        }
    }
}

struct AccountRecord: Equatable, Identifiable {
    let bareJID: BareJID
    let password: String
    let enabled: Bool
    let statusMessage: String?
    let storageID: String
    let xmppDatabaseKey: Data
    let createdAt: Date
    let updatedAt: Date

    var id: BareJID {
        bareJID
    }

    static func provisional(bareJID: BareJID, password: String) throws -> AccountRecord {
        let now = Date()
        return try AccountRecord(
            bareJID: bareJID,
            password: password,
            enabled: true,
            statusMessage: nil,
            storageID: Data.randomBytes(count: 18).lowerHexString,
            xmppDatabaseKey: Data.randomBytes(count: 32),
            createdAt: now,
            updatedAt: now
        )
    }

    func accountDirectoryURL(applicationSupportURL: URL) throws -> URL {
        let rootURL = try AppSharedPaths.accountsRootURL(applicationSupportURL: applicationSupportURL)
        let accountURL = rootURL.appendingPathComponent(storageID, isDirectory: true)
        try FileManager.default.createDirectory(at: accountURL, withIntermediateDirectories: true)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: accountURL.path
        )
        return accountURL
    }

    func xmppDatabaseURL(applicationSupportURL: URL) throws -> URL {
        try accountDirectoryURL(applicationSupportURL: applicationSupportURL)
            .appendingPathComponent("xmpp.sqlite3")
    }

    func databaseLockURL(applicationSupportURL: URL) throws -> URL {
        try accountDirectoryURL(applicationSupportURL: applicationSupportURL)
            .appendingPathComponent("database.lock")
    }

    func removeStorage(applicationSupportURL: URL) throws {
        let rootURL = try AppSharedPaths.accountsRootURL(applicationSupportURL: applicationSupportURL)
        let accountURL = rootURL.appendingPathComponent(storageID, isDirectory: true)
        if FileManager.default.fileExists(atPath: accountURL.path) {
            try FileManager.default.removeItem(at: accountURL)
        }
    }
}
