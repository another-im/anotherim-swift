import Foundation

extension AppEnvironment {
    /// The enabled accounts, as last read.
    var enabledAccounts: [BareJID] {
        accounts.filter(\.enabled).map(\.bareJID)
    }

    /// The enabled accounts, read from the backend when none was read yet.
    func enabledAccounts() async throws -> [BareJID] {
        try await accounts().filter(\.enabled).map(\.bareJID)
    }
}
