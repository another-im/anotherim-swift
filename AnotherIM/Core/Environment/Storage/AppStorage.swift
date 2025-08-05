import another_xmpp_swift
import Foundation
import OSLog
import SQLCipher
@preconcurrency import SQLiteDB

final actor AppStorage {
    private let oslog = Logger(subsystem: "another.ios", category: "app.db.log")
    private let db: Connection
    private let creds = CredsStorage(keychainName: Const.keychainName)

    init() {
        do {
            db = try DBManager.getEncrypted()
        } catch {
            oslog.error("Database initialization failed: \(error)")
            fatalError("Database initialization failed: \(error)")
        }
    }
}

extension AppStorage {
    func storePassword(password: String, for jid: String) {
        creds.setFor(jidStr: jid, args: ["password": password])
    }

    func removePassword(for jid: String) {
        creds.deleteFor(jidStr: jid)
    }

    func getPasswordForJid(_ jid: String) async -> String? {
        let credentials = creds.getFor(jidStr: jid)
        return credentials?["password"]
    }
}

extension AppStorage {
    func loadAccounts() -> [Account] {
        do {
            return try db.prepare(DBSchema.Accounts.table)
                .map { row in
                    Account(
                        bareJidStr: row[DBSchema.Accounts.bareJidStr],
                        isActive: row[DBSchema.Accounts.isActive]
                    )
                }
        } catch {
            oslog.error("Failed to load accounts: \(error)")
            return []
        }
    }

    func saveAccount(_ account: Account) {
        do {
            let insert = DBSchema.Accounts.table
                .insert(
                    DBSchema.Accounts.bareJidStr <- account.bareJidStr,
                    DBSchema.Accounts.isActive <- account.isActive
                )
            try db.run(insert)
        } catch {
            oslog.error("Failed to save account: \(error)")
        }
    }
}

extension AppStorage: another_xmpp_swift.ClientStorage {
    func getPasswordForAccount(_ bareJid: String) async -> String? {
        await getPasswordForJid(bareJid)
    }

    // MARK: Roster
    func getRoster(accountBareJid: String) async -> [another_xmpp_swift.RosterItem] {
        do {
            let row = try db.pluck(DBSchema.Roster.table.filter(DBSchema.Roster.bareJidStr == accountBareJid))
            guard let data = row?[DBSchema.Roster.data] else { return [] }
            return [another_xmpp_swift.RosterItem].fromData(data) ?? []
        } catch {
            let errStr = "\(error.localizedDescription)"
            oslog.debug("Database error: \(errStr)")
            return []
        }
    }

    func setRoster(accountBareJid: String, roster: [another_xmpp_swift.RosterItem]) async {
        do {
            guard let data = roster.toData() else {
                let errStr = "Roster to data conversion error for account \(accountBareJid)"
                oslog.debug("Database error: \(errStr)")
                return
            }
            let insert = DBSchema.Roster.table
                .insert(
                    or: .replace,
                    DBSchema.Roster.bareJidStr <- accountBareJid,
                    DBSchema.Roster.data <- data
                )
            try db.run(insert)
        } catch {
            let errStr = "\(error.localizedDescription)"
            oslog.debug("Database error: \(errStr)")
        }
    }

    func deleteRoster(accountBareJid: String) async {
        do {
            let delete = DBSchema.Roster.table
                .filter(DBSchema.Roster.bareJidStr == accountBareJid)
                .delete()
            try db.run(delete)
        } catch {
            let errStr = "\(error.localizedDescription)"
            oslog.debug("Database error: \(errStr)")
        }
    }

    func getRosterVer(accountBareJid: String) async -> String? {
        do {
            return try db.prepare(DBSchema.RosterVer.table.filter(DBSchema.RosterVer.bareJidStr == accountBareJid))
                .map { row in
                    row[DBSchema.RosterVer.ver]
                }
                .first
        } catch {
            let errStr = "\(error.localizedDescription)"
            oslog.debug("Database error: \(errStr)")
            return nil
        }
    }

    func setRosterVer(accountBareJid: String, version: String) async {
        do {
            let insert = DBSchema.RosterVer.table
                .insert(
                    or: .replace,
                    DBSchema.RosterVer.bareJidStr <- accountBareJid,
                    DBSchema.RosterVer.ver <- version
                )
            try db.run(insert)
        } catch {
            let errStr = "\(error.localizedDescription)"
            oslog.debug("Database error: \(errStr)")
        }
    }

    // MARK: Presence
    // TODO: Implement for presence
    func getPresence(accountBareJid _: String, contactBareJid _: String) async -> Data? { nil }
    func setPresence(accountBareJid _: String, contactBareJid _: String, presence _: Data) async {}
    func deletePresence(accountBareJid _: String, contactBareJid _: String) async {}

    // MARK: Caps
    func getCapsFeaturesForVer(ver: String) async -> [String]? {
        do {
            let row = try db.pluck(DBSchema.Caps.table.filter(DBSchema.Caps.ver == ver))
            guard let featuresData = row?[DBSchema.Caps.features] else { return nil }
            return [String].fromData(featuresData)
        } catch {
            let errStr = "\(error.localizedDescription)"
            oslog.debug("Database error: \(errStr)")
            return nil
        }
    }

    func setCapsFeaturesForVer(ver: String, features: [String]) async {
        do {
            guard let featuresData = features.toData() else { return }
            let insert = DBSchema.Caps.table
                .insert(
                    or: .replace,
                    DBSchema.Caps.ver <- ver,
                    DBSchema.Caps.features <- featuresData
                )
            try db.run(insert)
        } catch {
            let errStr = "\(error.localizedDescription)"
            oslog.debug("Database error: \(errStr)")
        }
    }

    func getCapsVerForJid(fullJid: String) async -> String? {
        do {
            let row = try db.pluck(DBSchema.CapsVer.table.filter(DBSchema.CapsVer.jid == fullJid))
            return row?[DBSchema.CapsVer.ver]
        } catch {
            let errStr = "\(error.localizedDescription)"
            oslog.debug("Database error: \(errStr)")
            return nil
        }
    }

    func setCapsVerForJid(fullJid: String, ver: String) async {
        do {
            let insert = DBSchema.CapsVer.table
                .insert(
                    or: .replace,
                    DBSchema.CapsVer.jid <- fullJid,
                    DBSchema.CapsVer.ver <- ver
                )
            try db.run(insert)
        } catch {
            let errStr = "\(error.localizedDescription)"
            oslog.debug("Database error: \(errStr)")
        }
    }

    func removeJidFromCaps(fullJid: String) async {
        do {
            let delete = DBSchema.CapsVer.table
                .filter(DBSchema.CapsVer.jid == fullJid)
                .delete()
            try db.run(delete)
        } catch {
            let errStr = "\(error.localizedDescription)"
            oslog.debug("Database error: \(errStr)")
        }
    }
}

// MARK: For OMEMO
// extension Storage {
//     func saveIdentity(identity: SignalIdentity, bareJID: String) async {
//         do {
//             let rec = OMEMOIdentityRecord(
//                 account: bareJID,
//                 name: identity.address.name,
//                 deviceId: Int(identity.address.deviceId),
//                 fingerprint: identity.fingerprint,
//                 key: identity.key,
//                 own: identity.own,
//                 local: identity.local,
//                 status: identity.status.rawValue
//             )
//             try await Database.shared.dbQueue.write { db in
//                 try rec.save(db)
//             }
//         } catch {
//             let errStr = "\(error.localizedDescription)"
//             oslog.debug("Database error: \(errStr)")
//         }
//     }
//
//     func getLocalIdentities(bareJID: String) async -> [SignalIdentity] {
//         do {
//             return try await Database.shared.dbQueue.read { db in
//                 try OMEMOIdentityRecord
//                     .filter(Column("account") == bareJID)
//                     .filter(Column("own") == true)
//                     .fetchAll(db)
//                     .map { SignalIdentity(
//                         address: .init(name: $0.name, deviceId: UInt32($0.deviceId)),
//                         status: SignalIdentityStatus(rawValue: $0.status) ?? .undecidedActive,
//                         fingerprint: $0.fingerprint,
//                         key: $0.key,
//                         own: $0.own,
//                         local: $0.local
//                     ) }
//             }
//         } catch {
//             let errStr = "\(error.localizedDescription)"
//             oslog.debug("Database error: \(errStr)")
//             return []
//         }
//     }
//
//     func getThisIdentity(bareJID: String) async -> SignalIdentity? {
//         let identites = await getLocalIdentities(bareJID: bareJID)
//         return identites.filter { $0.own == true && $0.local == true }.first
//     }
//
//     func getLastSignedPreKeyRecord(bareJid: String) async -> OMEMOSignedPreKeyRecord? {
//         do {
//             return try await Database.shared.dbQueue.read { db in
//                 try OMEMOSignedPreKeyRecord
//                     .filter(Column("account") == bareJid)
//                     .order(Column("timestamp").desc)
//                     .fetchAll(db)
//                     .first
//             }
//         } catch {
//             let errStr = "\(error.localizedDescription)"
//             oslog.debug("Database error: \(errStr)")
//             return nil
//         }
//     }
//
//     func getLastSignedPreKeyDate(bareJID: String) async -> Date? {
//         let lastSignedPreKey = await getLastSignedPreKeyRecord(bareJid: bareJID)
//         return lastSignedPreKey?.timestamp
//     }
//
//     func getLastSignedPreKeyId(bareJID: String) async -> UInt32 {
//         let lastSignedPreKey = await getLastSignedPreKeyRecord(bareJid: bareJID)
//         let lastId = lastSignedPreKey?.id ?? 0
//         return UInt32(lastId)
//     }
//
//     func getLastSignedPreKeyData(bareJID: String) async -> Data? {
//         let lastSignedPreKey = await getLastSignedPreKeyRecord(bareJid: bareJID)
//         return lastSignedPreKey?.key
//     }
//
//     func saveSignedPreKey(bareJID: String, key: Data, id: UInt32, timestamp: Date) async {
//         do {
//             let rec = OMEMOSignedPreKeyRecord(
//                 account: bareJID,
//                 id: Int(id),
//                 key: key,
//                 timestamp: timestamp
//             )
//             try await Database.shared.dbQueue.write { db in
//                 try rec.save(db)
//             }
//         } catch {
//             let errStr = "\(error.localizedDescription)"
//             oslog.debug("Database error: \(errStr)")
//         }
//         print(bareJID, key, id, timestamp)
//     }
//
//     func markAllPreKeysForDelete(bareJID: String) async {
//         do {
//             _ = try await Database.shared.dbQueue.write { db in
//                 try OMEMOPreKeyRecord
//                     .filter(Column("account") == bareJID)
//                     .updateAll(db, Column("markForDeletion").set(to: true))
//             }
//         } catch {
//             let errStr = "\(error.localizedDescription)"
//             oslog.debug("Database error: \(errStr)")
//         }
//     }
//
//     func getLastPreKeyId(bareJID: String) async -> UInt32 {
//         do {
//             return try await Database.shared.dbQueue.read { db in
//                 try OMEMOPreKeyRecord
//                     .filter(Column("account") == bareJID)
//                     .fetchAll(db)
//                     .map { UInt32($0.id) }
//                     .max() ?? 0
//             }
//         } catch {
//             let errStr = "\(error.localizedDescription)"
//             oslog.debug("Database error: \(errStr)")
//             return 0
//         }
//     }
//
//     func getValidPreKeyCount(bareJID: String) async -> UInt32 {
//         do {
//             return try await Database.shared.dbQueue.read { db in
//                 let cnt = try OMEMOPreKeyRecord
//                     .filter(Column("account") == bareJID)
//                     .filter(Column("markForDeletion") == false)
//                     .fetchCount(db)
//                 return UInt32(cnt)
//             }
//         } catch {
//             let errStr = "\(error.localizedDescription)"
//             oslog.debug("Database error: \(errStr)")
//             return 0
//         }
//     }
//
//     func savePreKey(bareJID: String, id: UInt32, key: Data) async {
//         do {
//             let rec = OMEMOPreKeyRecord(
//                 account: bareJID,
//                 id: Int(id),
//                 key: key,
//                 markForDeletion: false
//             )
//             try await Database.shared.dbQueue.write { db in
//                 try rec.save(db)
//             }
//         } catch {
//             let errStr = "\(error.localizedDescription)"
//             oslog.debug("Database error: \(errStr)")
//         }
//     }
//
//     func getValidPreKeys(bareJID: String) async -> [(id: UInt32, key: Data)] {
//         do {
//             return try await Database.shared.dbQueue.read { db in
//                 try OMEMOPreKeyRecord
//                     .filter(Column("account") == bareJID)
//                     .filter(Column("markForDeletion") == false)
//                     .fetchAll(db)
//                     .map { (UInt32($0.id), $0.key) }
//             }
//         } catch {
//             let errStr = "\(error.localizedDescription)"
//             oslog.debug("Database error: \(errStr)")
//             return []
//         }
//     }
// }
