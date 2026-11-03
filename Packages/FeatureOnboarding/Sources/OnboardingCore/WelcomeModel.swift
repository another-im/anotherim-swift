import AnotherModels
import Observation

/// The welcome's turned-off accounts: when every account on this device is
/// off, the welcome turns one on again (signing in to it again is refused).
@MainActor
@Observable
public final class WelcomeModel {
    public private(set) var disabled: [Account] = []
    /// The account being turned on.
    public private(set) var enabling: String?
    public var problem: String?

    private let client: OnboardingClient

    public init(client: OnboardingClient) {
        self.client = client
    }

    public func load() async {
        disabled = ((try? await client.accounts()) ?? []).filter { $0.connection == .disabled }
    }

    /// The app shows the account's chats once it is on.
    public func turnOn(_ jid: String) async {
        guard enabling == nil else { return }
        enabling = jid
        problem = nil
        defer { enabling = nil }
        do {
            try await client.enable(jid)
            disabled.removeAll { $0.jid == jid }
        } catch {
            problem = error.localizedDescription
        }
    }
}
