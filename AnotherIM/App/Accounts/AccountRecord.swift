import Foundation

enum AccountManagementError: Error, Equatable, LocalizedError {
    case alreadyExists(BareJID)
    case unavailable(BareJID)

    var errorDescription: String? {
        switch self {
        case .alreadyExists:
            return String(localized: .settingsAccountsErrorAlreadyExists)

        case .unavailable:
            return String(localized: .settingsAccountsErrorUnavailable)
        }
    }
}

enum AccountsAvailability: Equatable {
    case noAccounts
    case allDisabled
    case someEnabled

    init(accounts: [AccountRecord]) {
        if accounts.isEmpty {
            self = .noAccounts
        } else if accounts.contains(where: \.enabled) {
            self = .someEnabled
        } else {
            self = .allDisabled
        }
    }
}

/// One configured account, as the backend's store holds it (`account list`
/// + `account get`). The backend owns the password, the history and the
/// OMEMO keys; the app keeps nothing of its own per account any more
/// (TACKY-MIGRATION.md §5, D1).
struct AccountRecord: Equatable, Identifiable, Sendable {
    let bareJID: BareJID
    let enabled: Bool
    /// Empty for an account signed in with a device-link token.
    let password: String
    let websocketURL: String
    let host: String
    let port: Int

    var id: BareJID {
        bareJID
    }

    init(bareJID: BareJID, enabled: Bool, password: String = "", websocketURL: String = "", host: String = "", port: Int = 0) {
        self.bareJID = bareJID
        self.enabled = enabled
        self.password = password
        self.websocketURL = websocketURL
        self.host = host
        self.port = port
    }

    init?(_ info: AccountInfo) {
        guard let jid = try? BareJID(info.jid) else { return nil }
        self.init(
            bareJID: jid,
            enabled: info.enabled,
            password: info.password,
            websocketURL: info.websocketURL,
            host: info.host,
            port: info.port
        )
    }
}
