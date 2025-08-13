import Foundation
import SQLiteDB

enum DBHelpers {
    static func dbExists(name: String) -> Bool {
        // init file manager
        let fileManager = FileManager.default
        let appSupportURL = try? fileManager.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )
        guard let directoryURL = appSupportURL?.appendingPathComponent("anotherim", isDirectory: true) else {
            return false
        }
        let databaseURL = directoryURL.appendingPathComponent(name)

        // Check if the database file exists
        return fileManager.fileExists(atPath: databaseURL.path)
    }

    static func deleteDB(name: String) throws {
        // init file manager
        let fileManager = FileManager.default
        let appSupportURL = try fileManager.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )
        let directoryURL = appSupportURL.appendingPathComponent("anotherim", isDirectory: true)
        let databaseURL = directoryURL.appendingPathComponent(name)

        // Delete the database file if it exists
        if fileManager.fileExists(atPath: databaseURL.path) {
            try fileManager.removeItem(at: databaseURL)
        }
    }

    static func getDecrypted(name: String, key: String) throws -> Connection {
        // init file manager
        let fileManager = FileManager.default
        let appSupportURL = try fileManager.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )
        let directoryURL = appSupportURL.appendingPathComponent("anotherim", isDirectory: true)
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let databaseURL = directoryURL.appendingPathComponent(name)

        // Open or create the database
        let db = try Connection(databaseURL.path)
        try db.key(key)

        #if DEBUG
            print("\(name) database path: \(databaseURL.path)")
            db.trace { print($0) }
        #endif

        return db
    }
}
