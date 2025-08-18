import another_logger_swift
import another_xmpp_swift
import Foundation
import SQLCipher
import SQLiteDB

final actor ClientDB {
    private let connection: Connection
    private(set) var dbName: String

    // TODO: For future: avoid storing password in memory
    private let pass: String

    init(dbName: String, pass: String, opKey: String, logger: LogSink) throws {
        self.dbName = dbName
        self.pass = pass

        // Read DB file
        connection = try DBHelpers.getDecrypted(name: dbName, key: opKey, dbLogger: logger)

        let currentVersion = connection.userVersion ?? 0
        switch currentVersion {
        case 0:
            try ClientDB.migration0to1(connection: connection)
            connection.userVersion = 1
            logger.log("migration", .debug, "Migrated from version 0 to 1", nil, nil)

        default:
            logger.log("migration", .debug, "No migrations required. Current version: \(currentVersion)", nil, nil)
        }
    }
}

// MARK: - Migrations
private extension ClientDB {
    static func migration0to1(connection: Connection) throws {
        try connection.transaction {
            try connection.execute("CREATE TABLE IF NOT EXISTS client_info (key TEXT PRIMARY KEY, value TEXT);")
            try connection.execute("""
                CREATE TABLE IF NOT EXISTS roster (
                    id TEXT NOT NULL, 
                    contactBareJid TEXT NOT NULL, 
                    data BLOB NOT NULL, PRIMARY KEY (id)
                );
            """)
            try connection.execute("CREATE TABLE IF NOT EXISTS caps (ver TEXT PRIMARY KEY, features BLOB NOT NULL);")
            try connection.execute("CREATE TABLE IF NOT EXISTS capsver (jid TEXT PRIMARY KEY, ver TEXT NOT NULL);")
            try connection.execute("""
                CREATE TABLE IF NOT EXISTS omemo_devices (
                    bareJid TEXT NOT NULL, 
                    deviceIds BLOB NOT NULL, 
                    PRIMARY KEY (bareJid)
                );
            """)
            try connection.execute("""
                CREATE TABLE IF NOT EXISTS omemo_bundles (
                    bareJid TEXT NOT NULL,
                    deviceId INTEGER NOT NULL,
                    bundle BLOB NOT NULL,
                    PRIMARY KEY (bareJid, deviceId)
                );
            """)
            try connection.execute("""
                CREATE TABLE IF NOT EXISTS omemo_subscriptions (
                    bareJid TEXT NOT NULL, 
                    isSubscribed BOOLEAN NOT NULL DEFAULT TRUE, 
                    isOmemoAvailable BOOLEAN NOT NULL DEFAULT TRUE,
                    PRIMARY KEY (bareJid)
                );
            """)
            try connection.execute("""
                CREATE TABLE IF NOT EXISTS omemo_lists_hash (
                    bareJid TEXT NOT NULL, 
                    hash TEXT NOT NULL, 
                    PRIMARY KEY (bareJid)
                );
            """)
        }
    }
}

// MARK: - another_xmpp_swift.ClientStorage Conformance
extension ClientDB: another_xmpp_swift.ClientStorage {}

// MARK: - Roster
extension ClientDB {
    func getPassword() async -> String? {
        pass
    }

    func deleteRoster() async {
        do {
            let stmt = try connection.prepare("DELETE FROM roster;")
            try stmt.run()
        } catch {
            #if DEBUG
                print("Database error: \(error)")
            #endif
        }
    }

    func getRoster() async -> [another_xmpp_swift.RosterItem] {
        do {
            return try connection.prepare("SELECT data FROM roster;")
                .makeIterator()
                .compactMap {
                    guard let blob = $0[0] as? Blob else { return nil }
                    let data = Data.fromDatatypeValue(blob)
                    return another_xmpp_swift.RosterItem.fromData(data)
                }
        } catch {
            #if DEBUG
                print("Database error: \(error)")
            #endif
            return []
        }
    }

    func setRoster(roster: [another_xmpp_swift.RosterItem]) async {
        do {
            try connection.transaction {
                let stmt = try connection.prepare("DELETE FROM roster;")
                try stmt.run()
                for item in roster {
                    guard let data = item.toData() else {
                        #if DEBUG
                            print("Roster item to data conversion failed for \(item)")
                        #endif
                        continue
                    }
                    let stmt = try connection.prepare("INSERT OR REPLACE INTO roster (id, contactBareJid, data) VALUES (?, ?, ?);")
                    try stmt.run(item.id, item.jid, data.datatypeValue)
                }
            }
        } catch {
            #if DEBUG
                print("Database error: \(error)")
            #endif
        }
    }

    func getRosterVer() async -> String? {
        do {
            let row = try connection.prepare("SELECT value FROM client_info WHERE key = 'rosterver' LIMIT 1")
                .makeIterator()
                .next()
            let rosterver = row?[0] as? String
            return rosterver
        } catch {
            #if DEBUG
                print("Database error: \(error)")
            #endif
            return nil
        }
    }

    func setRosterVer(version: String) async {
        do {
            let stmt = try connection.prepare("INSERT OR REPLACE INTO client_info (key, value) VALUES ('rosterver', ?);")
            try stmt.run(version)
        } catch {
            #if DEBUG
                print("Database error: \(error)")
            #endif
        }
    }
}

// MARK: - Presence
// TODO: Implement presence storage
extension ClientDB {
    func getPresence(contactBareJid _: String) async -> Data? { nil }
    func setPresence(contactBareJid _: String, presence _: Data) async {}
    func deletePresence(contactBareJid _: String) async {}
}

// MARK: - Caps
extension ClientDB {
    func getCapsFeaturesForVer(ver: String) async -> [String]? {
        let row = try? connection.prepare("SELECT features FROM caps WHERE ver = ? LIMIT 1;")
            .bind(ver)
            .makeIterator()
            .next()
        guard let featuresData = row?[0] as? Blob else {
            #if DEBUG
                print("No features found for version \(ver)")
            #endif
            return nil
        }
        return [String].fromData(Data.fromDatatypeValue(featuresData))
    }

    func setCapsFeaturesForVer(ver: String, features: [String]) async {
        do {
            guard let featuresData = features.toData() else {
                #if DEBUG
                    print("Failed to convert features to data for version \(ver)")
                #endif
                return
            }
            let stmt = try connection.prepare("INSERT OR REPLACE INTO caps (ver, features) VALUES (?, ?);")
            try stmt.run(ver, featuresData.datatypeValue)
        } catch {
            #if DEBUG
                print("Database error: \(error)")
            #endif
        }
    }

    func getCapsVerForJid(fullJid: String) async -> String? {
        let row = try? connection.prepare("SELECT ver FROM capsver WHERE jid = ? LIMIT 1;")
            .bind(fullJid)
            .makeIterator()
            .next()
        guard let ver = row?[0] as? String else {
            #if DEBUG
                print("No caps version found for JID \(fullJid)")
            #endif
            return nil
        }
        return ver
    }

    func setCapsVerForJid(fullJid: String, ver: String) async {
        do {
            let stmt = try connection.prepare("INSERT OR REPLACE INTO capsver (jid, ver) VALUES (?, ?);")
            try stmt.run(fullJid, ver)
        } catch {
            #if DEBUG
                print("Database error: \(error)")
            #endif
        }
    }

    func removeJidFromCaps(fullJid: String) async {
        do {
            let stmt = try connection.prepare("DELETE FROM capsver WHERE jid = ?;")
            try stmt.run(fullJid)
        } catch {
            #if DEBUG
                print("Database error: \(error)")
            #endif
        }
    }
}

// MARK: - OMEMO
extension ClientDB {
    func getDeviceIdsFor(bareJid: String) async -> [UInt32] {
        let row = try? connection.prepare("SELECT deviceIds FROM omemo_devices WHERE bareJid = ? LIMIT 1;")
            .bind(bareJid)
            .makeIterator()
            .next()
        guard let blob = row?[0] as? Blob else { return [] }
        guard let deviceIds = [UInt32].fromData(Data.fromDatatypeValue(blob)) else {
            #if DEBUG
                print("Failed to decode device IDs for bare JID \(bareJid)")
            #endif
            return []
        }
        return deviceIds
    }

    func setDeviceIdsFor(bareJid: String, deviceIds: [UInt32]) async {
        do {
            guard let deviceIdsData = deviceIds.toData() else {
                #if DEBUG
                    print("Failed to convert device IDs to data for bare JID \(bareJid)")
                #endif
                return
            }
            let stmt = try connection.prepare("INSERT OR REPLACE INTO omemo_devices (bareJid, deviceIds) VALUES (?, ?);")
            try stmt.run(bareJid, deviceIdsData.datatypeValue)
        } catch {
            #if DEBUG
                print("Database error: \(error)")
            #endif
        }
    }

    func getBundlesFor(bareJid: String) async -> [(devceId: UInt32, bundle: Data)] {
        do {
            let rows = try connection.prepare("SELECT deviceId, bundle FROM omemo_bundles WHERE bareJid = ?;")
                .bind(bareJid)
                .makeIterator()
            return rows.compactMap { row in
                guard let deviceId = row[0] as? Int64, let blob = row[1] as? Blob else {
                    #if DEBUG
                        print("Invalid data for bare JID \(bareJid)")
                    #endif
                    return nil
                }
                return (UInt32(deviceId), Data.fromDatatypeValue(blob))
            }
        } catch {
            #if DEBUG
                print("Database error: \(error)")
            #endif
        }
        return []
    }

    func setBundlesFor(bareJid: String, bundles: [(devceId: UInt32, bundle: Data)]) async {
        do {
            try connection.transaction {
                for (deviceId, bundle) in bundles {
                    let stmt = try connection.prepare("INSERT OR REPLACE INTO omemo_bundles (bareJid, deviceId, bundle) VALUES (?, ?, ?);")
                    try stmt.run(bareJid, Int64(deviceId), bundle.datatypeValue)
                }
            }
        } catch {
            #if DEBUG
                print("Database error: \(error)")
            #endif
        }
    }

    func deleteBundlesFor(bareJid: String, deviceIds: [UInt32]) async {
        do {
            try connection.transaction {
                for deviceId in deviceIds {
                    let stmt = try connection.prepare("DELETE FROM omemo_bundles WHERE bareJid = ? AND deviceId = ?;")
                    try stmt.run(bareJid, Int64(deviceId))
                }
            }
        } catch {
            #if DEBUG
                print("Database error: \(error)")
            #endif
        }
    }

    func getOmemoSubscriptionFor(bareJid: String) async -> (Bool, Bool)? {
        let row = try? connection.prepare("SELECT isSubscribed, isOmemoAvailable FROM omemo_subscriptions WHERE bareJid = ? LIMIT 1;")
            .bind(bareJid)
            .makeIterator()
            .next()
        guard let isSubscribed = row?[0] as? Bool, let isOmemoAvailable = row?[1] as? Bool else {
            #if DEBUG
                print("No OMEMO subscription found for bare JID \(bareJid)")
            #endif
            return nil
        }
        return (isSubscribed, isOmemoAvailable)
    }

    func setOmemoSubscriptionFor(bareJid: String, isSubscribed: Bool, isOmemoAvailable: Bool) async {
        do {
            let stmt = try connection.prepare("INSERT OR REPLACE INTO omemo_subscriptions (bareJid, isSubscribed, isOmemoAvailable) VALUES (?, ?, ?);")
            try stmt.run(bareJid, isSubscribed, isOmemoAvailable)
        } catch {
            #if DEBUG
                print("Database error: \(error)")
            #endif
        }
    }

    func getLastDevicesListHash(bareJid: String) async -> String? {
        let row = try? connection.prepare("SELECT hash FROM omemo_lists_hash WHERE bareJid = ? LIMIT 1;")
            .bind(bareJid)
            .makeIterator()
            .next()
        return row?[0] as? String
    }

    func setLastDevicesListHash(bareJid: String, hash: String) async {
        do {
            let stmt = try connection.prepare("INSERT OR REPLACE INTO omemo_lists_hash (bareJid, hash) VALUES (?, ?);")
            try stmt.run(bareJid, hash)
        } catch {
            #if DEBUG
                print("Database error: \(error)")
            #endif
        }
    }

    func getLastUploadedBundleHash() async -> String? {
        do {
            let row = try connection.prepare("SELECT value FROM client_info WHERE key = 'bundleHash' LIMIT 1")
                .makeIterator()
                .next()
            let rosterver = row?[0] as? String
            return rosterver
        } catch {
            #if DEBUG
                print("Database error: \(error)")
            #endif
            return nil
        }
    }

    func setLastUploadedBundleHash(hash: String) async {
        do {
            let stmt = try connection.prepare("INSERT OR REPLACE INTO client_info (key, value) VALUES ('bundleHash', ?);")
            try stmt.run(hash)
        } catch {
            #if DEBUG
                print("Database error: \(error)")
            #endif
        }
    }
}
