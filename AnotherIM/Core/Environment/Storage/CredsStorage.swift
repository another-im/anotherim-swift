import Foundation
import KeychainAccess

final class CredsStorage {
    let keychainName: String

    init(keychainName: String) {
        self.keychainName = keychainName
    }

    func getFor(jidStr: String) -> [String: String]? {
        let keychain = Keychain(service: keychainName)
        if let data = keychain[data: jidStr], let creds = try? JSONDecoder().decode([String: String].self, from: data) {
            return creds
        } else {
            return nil
        }
    }

    func setFor(jidStr: String, args: [String: String]) {
        let keychain = Keychain(service: keychainName)
        if let data = try? JSONEncoder().encode(args) {
            keychain[data: jidStr] = data
        }
    }

    func deleteFor(jidStr: String) {
        let keychain = Keychain(service: keychainName)
        keychain[data: jidStr] = nil
    }
}
