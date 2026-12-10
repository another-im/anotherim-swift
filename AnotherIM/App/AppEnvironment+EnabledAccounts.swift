import Foundation

extension AppEnvironment {
    /// The enabled accounts, read from the backend when none was read yet.
    func enabledAccounts() async throws -> [BareJID] {
        try await accounts().filter(\.enabled).map(\.bareJID)
    }
}
