import another_xmpp_swift
import Foundation

final actor AppEnvironment {
    private(set) var accountsDB: AccountsDB?
    private(set) var clients: [String: another_xmpp_swift.ClientProto] = [:]
    private(set) var clientsDBs: [String: ClientDB] = [:]

    init() {
        // TODO: HIGHLY UNSECURE! Change this with proper key management
        accountsDB = try? AccountsDB(key: "12345")
    }

    func addClientDb(_ bareJidStr: String, _ clientDb: ClientDB) {
        clientsDBs[bareJidStr] = clientDb
    }

    func removeClientDb(_ bareJidStr: String) {
        clientsDBs.removeValue(forKey: bareJidStr)
    }

    func addClient(_ client: another_xmpp_swift.ClientProto) {
        clients[client.bareJid] = client
    }

    func removeClient(_ bareJidStr: String) {
        clients.removeValue(forKey: bareJidStr)
    }
}
