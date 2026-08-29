import Foundation
import SQLiteDB

// MARK: - Store errors
enum AccountsStoreError: Error, Equatable {
    case missingAccount(String)
    case invalidAccountRecord(String)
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
        try Self.createSchema(connection)
        try Self.protectFile(at: databaseURL)
    }
}

// MARK: - Public
extension AccountsStore {
    func accounts() throws -> [AccountRecord] {
        try fetchAccounts(connection.prepare("""
        SELECT
            bare_jid,
            password,
            enabled,
            status_message,
            storage_id,
            xmpp_database_key,
            created_at_ms,
            updated_at_ms
        FROM accounts
        ORDER BY updated_at_ms DESC
        """))
    }

    func enabledAccounts() throws -> [AccountRecord] {
        try fetchAccounts(connection.prepare("""
        SELECT
            bare_jid,
            password,
            enabled,
            status_message,
            storage_id,
            xmpp_database_key,
            created_at_ms,
            updated_at_ms
        FROM accounts
        WHERE enabled = 1
        ORDER BY updated_at_ms DESC
        """))
    }

    func containsAccount(_ bareJID: BareJID) throws -> Bool {
        try account(for: bareJID) != nil
    }

    func accountsCount() throws -> Int {
        let statement = try connection.prepare("SELECT COUNT(*) FROM accounts")
        for row in statement {
            return Int(row[0] as? Int64 ?? 0)
        }
        return 0
    }

    func saveAccount(_ account: AccountRecord) throws -> AccountRecord {
        guard account.xmppDatabaseKey.count == 32 else {
            throw AccountsStoreError.invalidAccountRecord(account.bareJID.rawValue)
        }
        guard try self.account(for: account.bareJID) == nil else {
            throw AccountManagementError.alreadyExists(account.bareJID)
        }

        let statement = try connection.prepare("""
        INSERT INTO accounts (
            bare_jid,
            password,
            enabled,
            status_message,
            storage_id,
            xmpp_database_key,
            created_at_ms,
            updated_at_ms
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        """)

        try statement.run(
            account.bareJID.rawValue,
            account.password,
            account.enabled ? 1 : 0,
            account.statusMessage ?? "",
            account.storageID,
            Blob(bytes: Array(account.xmppDatabaseKey)),
            Int64(account.createdAt.timeIntervalSince1970 * 1000),
            Int64(Date().timeIntervalSince1970 * 1000)
        )

        return try requiredAccount(account.bareJID)
    }

    func setAccountEnabled(_ enabled: Bool, for bareJID: BareJID) throws -> AccountRecord {
        let statement = try connection.prepare("""
        UPDATE accounts
        SET enabled = ?, updated_at_ms = ?
        WHERE bare_jid = ?
        """)
        try statement.run(
            enabled ? 1 : 0,
            Int64(Date().timeIntervalSince1970 * 1000),
            bareJID.rawValue
        )
        return try requiredAccount(bareJID)
    }

    func setStatusMessage(_ statusMessage: String?, for bareJID: BareJID) throws -> AccountRecord {
        let statement = try connection.prepare("""
        UPDATE accounts
        SET status_message = ?, updated_at_ms = ?
        WHERE bare_jid = ?
        """)
        try statement.run(
            statusMessage ?? "",
            Int64(Date().timeIntervalSince1970 * 1000),
            bareJID.rawValue
        )
        return try requiredAccount(bareJID)
    }

    func setPassword(_ password: String, for bareJID: BareJID) throws -> AccountRecord {
        guard !password.isEmpty else {
            throw AccountsStoreError.invalidAccountRecord(bareJID.rawValue)
        }
        let statement = try connection.prepare("""
        UPDATE accounts
        SET password = ?, updated_at_ms = ?
        WHERE bare_jid = ?
        """)
        try statement.run(
            password,
            Int64(Date().timeIntervalSince1970 * 1000),
            bareJID.rawValue
        )
        return try requiredAccount(bareJID)
    }

    func removeAccount(_ bareJID: BareJID) throws {
        let statement = try connection.prepare("DELETE FROM accounts WHERE bare_jid = ?")
        try statement.run(bareJID.rawValue)
    }
}

// MARK: - Private
private extension AccountsStore {
    func account(for bareJID: BareJID) throws -> AccountRecord? {
        let statement = try connection.prepare("""
        SELECT
            bare_jid,
            password,
            enabled,
            status_message,
            storage_id,
            xmpp_database_key,
            created_at_ms,
            updated_at_ms
        FROM accounts
        WHERE bare_jid = ?
        """)
        return try fetchAccounts(statement.bind(bareJID.rawValue)).first
    }

    func requiredAccount(_ bareJID: BareJID) throws -> AccountRecord {
        guard let account = try account(for: bareJID) else {
            throw AccountsStoreError.missingAccount(bareJID.rawValue)
        }
        return account
    }

    func fetchAccounts(_ statement: Statement) throws -> [AccountRecord] {
        var accounts: [AccountRecord] = []
        for row in statement {
            guard
                let bareJIDValue = row[0] as? String,
                let password = row[1] as? String,
                let enabled = row[2] as? Int64,
                let statusMessage = row[3] as? String,
                let storageID = row[4] as? String,
                let databaseKey = row[5] as? Blob,
                let createdAtMilliseconds = row[6] as? Int64,
                let updatedAtMilliseconds = row[7] as? Int64,
                let bareJID = try? BareJID(bareJIDValue),
                databaseKey.bytes.count == 32
            else {
                throw AccountsStoreError.invalidAccountRecord(String(describing: row[0]))
            }

            accounts.append(AccountRecord(
                bareJID: bareJID,
                password: password,
                enabled: enabled == 1,
                statusMessage: statusMessage.isEmpty ? nil : statusMessage,
                storageID: storageID,
                xmppDatabaseKey: Data(databaseKey.bytes),
                createdAt: Date(timeIntervalSince1970: Double(createdAtMilliseconds) / 1000),
                updatedAt: Date(timeIntervalSince1970: Double(updatedAtMilliseconds) / 1000)
            ))
        }
        return accounts
    }

    static func createSchema(_ connection: Connection) throws {
        let version = connection.userVersion ?? 0
        guard version <= 2 else {
            throw AccountsStoreError.unsupportedSchemaVersion(version)
        }

        if version == 0 {
            try connection.transaction {
                try connection.execute("""
                CREATE TABLE accounts (
                    bare_jid TEXT NOT NULL PRIMARY KEY,
                    password TEXT NOT NULL,
                    enabled INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
                    status_message TEXT NOT NULL DEFAULT '',
                    storage_id TEXT NOT NULL UNIQUE,
                    xmpp_database_key BLOB NOT NULL CHECK (length(xmpp_database_key) = 32),
                    created_at_ms INTEGER NOT NULL,
                    updated_at_ms INTEGER NOT NULL
                ) WITHOUT ROWID
                """)
                try connection.execute("""
                CREATE INDEX accounts_enabled_updated_idx
                ON accounts(enabled, updated_at_ms DESC)
                """)
                connection.userVersion = 2
            }
            return
        }

        guard version == 1 else { return }
        try connection.transaction {
            try connection.execute("ALTER TABLE accounts ADD COLUMN status_message TEXT NOT NULL DEFAULT ''")
            connection.userVersion = 2
        }
    }

    static func protectFile(at url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
    }
}
