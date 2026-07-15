import Foundation
import SQLiteDB

// // MARK: - Store errors
// enum AccountsStoreError: Error, Equatable {
//     case missingAccount(String)
//     case invalidAccountRecord(String)
//     case unsupportedSchemaVersion(Int32)
// }
//
// // MARK: - Store
// final actor AccountsStore {
//     private let connection: Connection
//
//     init(databaseURL: URL, key: Data) throws {
//         guard key.count == 32 else {
//             throw AccountsVaultError.invalidKeySize(key.count)
//         }
//
//         try FileManager.default.createDirectory(
//             at: databaseURL.deletingLastPathComponent(),
//             withIntermediateDirectories: true
//         )
//
//         connection = try Connection(databaseURL.path)
//         try connection.key(key.base64EncodedString())
//         try connection.execute("SELECT count(*) FROM sqlite_master")
//         try Self.createSchema(connection)
//         try Self.protectFile(at: databaseURL)
//     }
// }
//
// // MARK: - Public
// extension AccountsStore {
//     func accounts() throws -> [AccountRecord] {
//         try fetchAccounts(connection.prepare("""
//         SELECT
//             bare_jid,
//             password,
//             enabled,
//             storage_id,
//             xmpp_database_key,
//             created_at_ms,
//             updated_at_ms
//         FROM accounts
//         ORDER BY updated_at_ms DESC
//         """))
//     }
//
//     func enabledAccounts() throws -> [AccountRecord] {
//         try fetchAccounts(connection.prepare("""
//         SELECT
//             bare_jid,
//             password,
//             enabled,
//             storage_id,
//             xmpp_database_key,
//             created_at_ms,
//             updated_at_ms
//         FROM accounts
//         WHERE enabled = 1
//         ORDER BY updated_at_ms DESC
//         """))
//     }
//
//     func accountsCount() throws -> Int {
//         let statement = try connection.prepare("SELECT COUNT(*) FROM accounts")
//         for row in statement {
//             return Int(row[0] as? Int64 ?? 0)
//         }
//         return 0
//     }
//
//     func saveAccount(_ account: AccountRecord) throws -> AccountRecord {
//         guard account.xmppDatabaseKey.count == 32 else {
//             throw AccountsStoreError.invalidAccountRecord(account.bareJID.rawValue)
//         }
//
//         let statement = try connection.prepare("""
//         INSERT INTO accounts (
//             bare_jid,
//             password,
//             enabled,
//             storage_id,
//             xmpp_database_key,
//             created_at_ms,
//             updated_at_ms
//         ) VALUES (?, ?, ?, ?, ?, ?, ?)
//         ON CONFLICT(bare_jid) DO UPDATE SET
//             password = excluded.password,
//             enabled = excluded.enabled,
//             storage_id = excluded.storage_id,
//             xmpp_database_key = excluded.xmpp_database_key,
//             updated_at_ms = excluded.updated_at_ms
//         """)
//
//         try statement.run(
//             account.bareJID.rawValue,
//             account.password,
//             account.enabled ? 1 : 0,
//             account.storageID,
//             Blob(bytes: Array(account.xmppDatabaseKey)),
//             Int64(account.createdAt.timeIntervalSince1970 * 1000),
//             Int64(Date().timeIntervalSince1970 * 1000)
//         )
//
//         guard let saved = try self.account(for: account.bareJID) else {
//             throw AccountsStoreError.missingAccount(account.bareJID.rawValue)
//         }
//         return saved
//     }
//
//     func setAccountEnabled(_ enabled: Bool, for bareJID: BareJID) throws -> AccountRecord {
//         let statement = try connection.prepare("""
//         UPDATE accounts
//         SET enabled = ?, updated_at_ms = ?
//         WHERE bare_jid = ?
//         """)
//         try statement.run(
//             enabled ? 1 : 0,
//             Int64(Date().timeIntervalSince1970 * 1000),
//             bareJID.rawValue
//         )
//
//         guard let updated = try account(for: bareJID) else {
//             throw AccountsStoreError.missingAccount(bareJID.rawValue)
//         }
//         return updated
//     }
//
//     func removeAccount(_ bareJID: BareJID) throws {
//         let statement = try connection.prepare("DELETE FROM accounts WHERE bare_jid = ?")
//         try statement.run(bareJID.rawValue)
//     }
// }
//
// // MARK: - Private
// private extension AccountsStore {
//     func account(for bareJID: BareJID) throws -> AccountRecord? {
//         let statement = try connection.prepare("""
//         SELECT
//             bare_jid,
//             password,
//             enabled,
//             storage_id,
//             xmpp_database_key,
//             created_at_ms,
//             updated_at_ms
//         FROM accounts
//         WHERE bare_jid = ?
//         """)
//         return try fetchAccounts(statement.bind(bareJID.rawValue)).first
//     }
//
//     func fetchAccounts(_ statement: Statement) throws -> [AccountRecord] {
//         var accounts: [AccountRecord] = []
//         for row in statement {
//             guard
//                 let bareJIDValue = row[0] as? String,
//                 let password = row[1] as? String,
//                 let enabled = row[2] as? Int64,
//                 let storageID = row[3] as? String,
//                 let databaseKey = row[4] as? Blob,
//                 let createdAtMilliseconds = row[5] as? Int64,
//                 let updatedAtMilliseconds = row[6] as? Int64,
//                 let bareJID = try? BareJID(bareJIDValue),
//                 databaseKey.bytes.count == 32
//             else {
//                 throw AccountsStoreError.invalidAccountRecord(String(describing: row[0]))
//             }
//
//             accounts.append(AccountRecord(
//                 bareJID: bareJID,
//                 password: password,
//                 enabled: enabled == 1,
//                 storageID: storageID,
//                 xmppDatabaseKey: Data(databaseKey.bytes),
//                 createdAt: Date(timeIntervalSince1970: Double(createdAtMilliseconds) / 1000),
//                 updatedAt: Date(timeIntervalSince1970: Double(updatedAtMilliseconds) / 1000)
//             ))
//         }
//         return accounts
//     }
//
//     static func createSchema(_ connection: Connection) throws {
//         let version = connection.userVersion ?? 0
//         guard version <= 1 else {
//             throw AccountsStoreError.unsupportedSchemaVersion(version)
//         }
//         guard version == 0 else { return }
//
//         try connection.transaction {
//             try connection.execute("""
//             CREATE TABLE accounts (
//                 bare_jid TEXT NOT NULL PRIMARY KEY,
//                 password TEXT NOT NULL,
//                 enabled INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
//                 storage_id TEXT NOT NULL UNIQUE,
//                 xmpp_database_key BLOB NOT NULL CHECK (length(xmpp_database_key) = 32),
//                 created_at_ms INTEGER NOT NULL,
//                 updated_at_ms INTEGER NOT NULL
//             ) WITHOUT ROWID
//             """)
//             try connection.execute("""
//             CREATE INDEX accounts_enabled_updated_idx
//             ON accounts(enabled, updated_at_ms DESC)
//             """)
//             connection.userVersion = 1
//         }
//     }
//
//     static func protectFile(at url: URL) throws {
//         guard FileManager.default.fileExists(atPath: url.path) else { return }
//         try FileManager.default.setAttributes(
//             [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
//             ofItemAtPath: url.path
//         )
//     }
// }
