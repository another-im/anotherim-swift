import another_logger_swift
import Foundation
import SQLiteDB

private let folderName = "anotherim"

enum DBHelpers {
    static func dbExists(name: String) -> Bool {
        // init file manager
        let fileManager = FileManager.default
        let appSupportURL = try? fileManager.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )
        guard let directoryURL = appSupportURL?.appendingPathComponent(folderName, isDirectory: true) else {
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
        let directoryURL = appSupportURL.appendingPathComponent(folderName, isDirectory: true)
        let databaseURL = directoryURL.appendingPathComponent(name)

        // Delete the database file if it exists
        if fileManager.fileExists(atPath: databaseURL.path) {
            try fileManager.removeItem(at: databaseURL)
        }
    }

    static func getDecrypted(name: String, key: String, dbLogger: LogSink) throws -> Connection {
        dbLogger.log("open", .debug, "Opening database: \(name)", nil, nil)

        // init file manager
        let fileManager = FileManager.default
        let appSupportURL = try fileManager.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )
        let directoryURL = appSupportURL.appendingPathComponent(folderName, isDirectory: true)
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let databaseURL = directoryURL.appendingPathComponent(name)

        // Open or create the database
        let db = try Connection(databaseURL.path)
        try db.key(key)

        db.trace { dbLogger.log("trace", .debug, $0, nil, nil) }

        return db
    }

    static func pathsForJid(_ jid: String) throws -> (URL, URL) {
        let fileManager = FileManager.default
        let appSupportURL = try fileManager.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )
        let directoryURL = appSupportURL.appendingPathComponent(folderName, isDirectory: true)
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        let opURL = directoryURL.appendingPathComponent("\(jid)__op.sqlite")
        let omemoURL = directoryURL.appendingPathComponent("\(jid)__omemo.sqlite")
        return (opURL, omemoURL)
    }
}
