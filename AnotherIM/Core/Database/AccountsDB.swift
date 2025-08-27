import another_logger_swift
import Foundation
import SQLCipher
import SQLiteDB

private let accountsDBName = "accounts_db.sqlite"

final actor AccountsDB {
    private let connection: Connection

    init(key: String, logger: LogSink) throws {
        // Read DB file
        connection = try DBHelpers.getDecrypted(name: accountsDBName, key: key, dbLogger: logger)

        let currentVersion = connection.userVersion ?? 0
        switch currentVersion {
        case 0:
            try AccountsDB.migration0to1(connection: connection)
            connection.userVersion = 1

        default:
            #if DEBUG
                print("No migrations required. Current version: \(currentVersion)")
            #endif
        }
    }
}

private extension AccountsDB {
    static func migration0to1(connection: Connection) throws {
        try connection.execute("""
            CREATE TABLE IF NOT EXISTS accounts (
                bareJid TEXT NOT NULL,
                password TEXT NOT NULL,
                isActive INTEGER NOT NULL DEFAULT 1,
                isSelected INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (bareJid)
            );
        """)
    }
}

extension AccountsDB {
    func getAccounts() throws -> [Account] {
        let rows = try connection.prepare("SELECT bareJid, password, isActive, isSelected FROM accounts")
            .makeIterator()
        var accounts: [Account] = []
        for row in rows {
            guard
                let bareJid = row[0] as? String,
                let password = row[1] as? String,
                let isActive = row[2] as? Int64,
                let isSelected = row[3] as? Int64
            else {
                continue
            }

            accounts.append(Account(
                bareJidStr: bareJid,
                password: password,
                isActive: isActive == 1,
                isSelected: isSelected == 1
            ))
        }
        return accounts
    }

    func addAccount(bareJid: String, password: String) throws {
        let stmt = try connection.prepare("INSERT INTO accounts (bareJid, password, isActive, isSelected) VALUES (?, ?, ?, ?)")
        try stmt.run(bareJid, password, 1, 1)
    }

    func removeAccount(_ bareJid: String) throws {
        let stmt = try connection.prepare("DELETE FROM accounts WHERE bareJid = ?")
        try stmt.run(bareJid)
    }

    func makeAccountActive(_ bareJid: String, _ isActive: Bool) throws {
        let stmt = try connection.prepare("UPDATE accounts SET isActive = ? WHERE bareJid = ?")
        try stmt.run(isActive ? 1 : 0, bareJid)
    }

    func markSelected(_ bareJid: String) throws {
        try connection.transaction {
            let deselectStmt = try connection.prepare("UPDATE accounts SET isSelected = 0")
            try deselectStmt.run()

            let selectStmt = try connection.prepare("UPDATE accounts SET isSelected = 1 WHERE bareJid = ?")
            try selectStmt.run(bareJid)
        }
    }
}
