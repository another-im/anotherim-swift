import AnotherXMPPC
import Foundation

// MARK: - Shared configuration

enum AppSharedConfiguration {
    static let appGroupIdentifierInfoKey = "ANOTHERIM_APP_GROUP_IDENTIFIER"
    static let keychainAccessGroupInfoKey = "ANOTHERIM_KEYCHAIN_ACCESS_GROUP"

    static var appGroupIdentifier: String? {
        Bundle.main.object(forInfoDictionaryKey: appGroupIdentifierInfoKey) as? String
    }

    static var keychainAccessGroup: String? {
        Bundle.main.object(forInfoDictionaryKey: keychainAccessGroupInfoKey) as? String
    }
}
