import another_xmpp
import Foundation
import SQLiteDB

// MARK: - Store errors
enum AccountsStoreError: Error, Equatable {
    case missingAccountsStore
    case missingAccount(String)
    case unsupportedSchemaVersion(Int32)
}

// MARK: - Store
final actor AccountsStore {
    private let connection: Connection

    init(databaseURL: URL, key: Data) throws {
        guard key.count == 32 else {
            throw AccountsVaultError.invalidKeySize(key.count)
        }

        try FileManager.default.createDirectory(
            at: databaseURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        connection = try Connection(databaseURL.path)
        try connection.key(key.base64EncodedString())
        try connection.execute("SELECT count(*) FROM sqlite_master")
        try Self.migrate(connection)
        try Self.protectFile(at: databaseURL)
    }
}

// MARK: - Public
extension AccountsStore {
    func accounts() throws -> [AccountRecord] {
        try fetchAccounts(whereClause: "1 = 1")
    }

    func accountsCount() throws -> Int {
        let statement = try connection.prepare("SELECT COUNT(*) FROM accounts")
        for row in statement {
            if let count = row[0] as? Int64 {
                return Int(count)
            }
        }
        return 0
    }

    func enabledAccounts() throws -> [AccountRecord] {
        try fetchAccounts(whereClause: "enabled = 1")
    }

    func saveAccount(bareJid: BareJID, password: String, enabled: Bool = true) throws -> AccountRecord {
        let timestamp = Date().timeIntervalSince1970

        try connection.transaction {
            let statement = try connection.prepare("""
            INSERT INTO accounts (
                bare_jid,
                password,
                enabled,
                storage_name,
                xmpp_key,
                omemo_key,
                attachments_key,
                created_at,
                updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(bare_jid) DO UPDATE SET
                password = excluded.password,
                enabled = excluded.enabled,
                updated_at = excluded.updated_at
            """)
            try statement.run(
                bareJid.rawValue,
                password,
                enabled ? 1 : 0,
                Data.randomBytes(count: 18).lowerHexString,
                Data.randomBytes(count: 32).base64EncodedString(),
                Data.randomBytes(count: 32).base64EncodedString(),
                Data.randomBytes(count: 32).base64EncodedString(),
                timestamp,
                timestamp
            )
        }

        guard let account = try account(for: bareJid) else {
            throw AccountsStoreError.missingAccount(bareJid.rawValue)
        }

        return account
    }
}

// MARK: - Private
private extension AccountsStore {
    private func account(for bareJid: BareJID) throws -> AccountRecord? {
        let escapedJid = bareJid.rawValue.replacingOccurrences(of: "'", with: "''")
        return try fetchAccounts(whereClause: "bare_jid = '\(escapedJid)'").first
    }

    private func fetchAccounts(whereClause: String) throws -> [AccountRecord] {
        let statement = try connection.prepare("""
        SELECT
            bare_jid,
            password,
            enabled,
            storage_name,
            xmpp_key,
            omemo_key,
            attachments_key,
            created_at,
            updated_at
        FROM accounts
        WHERE \(whereClause)
        ORDER BY updated_at DESC
        """)

        var accounts: [AccountRecord] = []

        for row in statement {
            guard
                let bareJidRawValue = row[0] as? String,
                let password = row[1] as? String,
                let enabled = row[2] as? Int64,
                let storageName = row[3] as? String,
                let xmppKeyString = row[4] as? String,
                let omemoKeyString = row[5] as? String,
                let attachmentsKeyString = row[6] as? String,
                let xmppKey = Data(base64Encoded: xmppKeyString),
                let omemoKey = Data(base64Encoded: omemoKeyString),
                let attachmentsKey = Data(base64Encoded: attachmentsKeyString),
                let createdAt = row[7] as? Double,
                let updatedAt = row[8] as? Double
            else {
                continue
            }

            try accounts.append(AccountRecord(
                bareJid: BareJID(bareJidRawValue),
                password: password,
                enabled: enabled == 1,
                storageName: storageName,
                xmppDatabaseKey: xmppKey,
                omemoDatabaseKey: omemoKey,
                attachmentsKey: attachmentsKey,
                createdAt: Date(timeIntervalSince1970: createdAt),
                updatedAt: Date(timeIntervalSince1970: updatedAt)
            ))
        }

        return accounts
    }

    private static func migrate(_ connection: Connection) throws {
        let version = connection.userVersion ?? 0
        guard version <= 1 else { throw AccountsStoreError.unsupportedSchemaVersion(version) }
        guard version < 1 else { return }
        try connection.transaction {
            try connection.execute("""
            CREATE TABLE IF NOT EXISTS accounts (
                bare_jid TEXT NOT NULL PRIMARY KEY,
                password TEXT NOT NULL,
                enabled INTEGER NOT NULL DEFAULT 1,
                storage_name TEXT NOT NULL,
                xmpp_key TEXT NOT NULL,
                omemo_key TEXT NOT NULL,
                attachments_key TEXT NOT NULL,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL
            )
            """)
            try connection.execute("""
            CREATE INDEX IF NOT EXISTS idx_accounts_enabled
            ON accounts(enabled)
            """)
            connection.userVersion = 1
        }
    }

    private static func protectFile(at url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return
        }
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
    }
}
