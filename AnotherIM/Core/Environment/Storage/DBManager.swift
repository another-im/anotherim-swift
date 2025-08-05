import Foundation
import SQLCipher
import SQLiteDB

enum DBManager {
    static func getEncrypted() throws -> Connection {
        // init file manager
        let fileManager = FileManager.default
        let appSupportURL = try fileManager.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )
        let directoryURL = appSupportURL.appendingPathComponent("anotherim", isDirectory: true)
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let databaseURL = directoryURL.appendingPathComponent("db.sqlite")

        // Open or create the database
        let db = try Connection(databaseURL.path)
        try db.key(DBManager.key)

        #if DEBUG
            print("Database path: \(databaseURL.path)")
            db.trace { print($0) }
        #endif

        // Apply migrations
        let currentVersion = db.userVersion ?? 0
        switch currentVersion {
        case 0:
            try DBManager.migration0to1(db: db)
            db.userVersion = 1

        default:
            #if DEBUG
                print("No migrations required. Current version: \(currentVersion)")
            #endif
        }

        return db
    }

    // TODO: UNSECURE! Change this to a secure pin (user should set this at first launch)
    private static var key: String {
        let key = "anotherim"
        return key
    }
}

extension DBManager {
    static func migration0to1(db: Connection) throws {
        // Accounts
        try db.run(DBSchema.Accounts.table.create(ifNotExists: true) { tab in
            tab.column(DBSchema.Accounts.id, primaryKey: .autoincrement)
            tab.column(DBSchema.Accounts.bareJidStr, unique: true)
            tab.column(DBSchema.Accounts.isActive, defaultValue: true)
        })

        // Roster
        try db.run(DBSchema.Roster.table.create(ifNotExists: true) { tab in
            tab.column(DBSchema.Roster.bareJidStr, primaryKey: true)
            tab.column(DBSchema.Roster.data)
        })

        try db.run(DBSchema.RosterVer.table.create(ifNotExists: true) { tab in
            tab.column(DBSchema.RosterVer.bareJidStr, primaryKey: true)
            tab.column(DBSchema.RosterVer.ver)
        })

        // Caps
        try db.run(DBSchema.Caps.table.create(ifNotExists: true) { tab in
            tab.column(DBSchema.Caps.ver, primaryKey: true)
            tab.column(DBSchema.Caps.features)
        })

        try db.run(DBSchema.CapsVer.table.create(ifNotExists: true) { tab in
            tab.column(DBSchema.CapsVer.jid, primaryKey: true)
            tab.column(DBSchema.CapsVer.ver)
        })
    }
}

enum DBSchema {
    enum Accounts {
        static var table: Table { Table("accounts") }
        static var id: SQLExpression<Int64> { SQLExpression<Int64>("id") }
        static var bareJidStr: SQLExpression<String> { SQLExpression<String>("bareJidStr") }
        static var isActive: SQLExpression<Bool> { SQLExpression<Bool>("isActive") }
    }

    enum Roster {
        static var table: Table { Table("roster") }
        static var bareJidStr: SQLExpression<String> { SQLExpression<String>("bareJidStr") }
        static var data: SQLExpression<Data> { SQLExpression<Data>("data") }
    }

    enum RosterVer {
        static var table: Table { Table("rosterver") }
        static var bareJidStr: SQLExpression<String> { SQLExpression<String>("bareJidStr") }
        static var ver: SQLExpression<String> { SQLExpression<String>("ver") }
    }

    enum Caps {
        static var table: Table { Table("caps") }
        static var ver: SQLExpression<String> { SQLExpression<String>("ver") }
        static var features: SQLExpression<Data> { SQLExpression<Data>("features") }
    }

    enum CapsVer {
        static var table: Table { Table("capsver") }
        static var jid: SQLExpression<String> { SQLExpression<String>("jid") }
        static var ver: SQLExpression<String> { SQLExpression<String>("ver") }
    }
}
