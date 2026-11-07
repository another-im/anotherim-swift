import Foundation

/// One account's roster, as the contacts tab lists it.
public struct AccountContacts: Identifiable, Hashable, Sendable {
    public var id: String { account }
    public var account: String
    /// Itself left out.
    public var contacts: [Contact]

    public init(account: String, contacts: [Contact]) {
        (self.account, self.contacts) = (account, contacts)
    }
}

/// The contacts tab: every enabled account's roster and what can be done to
/// someone in it. A failing write throws in the server's words; the tab reads
/// everything again on `changes`.
public struct ContactsClient: Sendable {
    /// The enabled accounts' rosters, in the accounts' order.
    public var contacts: @MainActor @Sendable () async throws -> [AccountContacts]
    /// Every enabled account's people asking to see our status.
    public var requests: @MainActor @Sendable () async -> [ContactRequest]
    /// A roster, a presence, the block list, a request or an account changed.
    public var changes: @MainActor @Sendable () -> AsyncStream<Void>
    /// The roster's name; "" leaves the name to them.
    public var rename: @MainActor @Sendable (_ contact: ChatID, _ name: String) async throws -> Void
    /// Ask to see their status.
    public var requestSubscription: @MainActor @Sendable (_ contact: ChatID) async throws -> Void
    /// Let them see our status (answering their request), or stop.
    public var setSharing: @MainActor @Sendable (_ contact: ChatID, _ shared: Bool) async throws -> Void
    public var setBlocked: @MainActor @Sendable (_ contact: ChatID, _ blocked: Bool) async throws -> Void
    /// Off the roster, and their chat deleted from this device.
    public var remove: @MainActor @Sendable (_ contact: ChatID) async throws -> Void
    /// Fetch their picture again, past the cache.
    public var refreshAvatar: @MainActor @Sendable (_ contact: ChatID) async -> Void
    /// The roster groups they are in; the name stays.
    public var setGroups: @MainActor @Sendable (_ contact: ChatID, _ groups: [String]) async throws -> Void

    public init(
        contacts: @escaping @MainActor @Sendable () async throws -> [AccountContacts],
        requests: @escaping @MainActor @Sendable () async -> [ContactRequest],
        changes: @escaping @MainActor @Sendable () -> AsyncStream<Void>,
        rename: @escaping @MainActor @Sendable (ChatID, String) async throws -> Void,
        requestSubscription: @escaping @MainActor @Sendable (ChatID) async throws -> Void,
        setSharing: @escaping @MainActor @Sendable (ChatID, Bool) async throws -> Void,
        setBlocked: @escaping @MainActor @Sendable (ChatID, Bool) async throws -> Void,
        remove: @escaping @MainActor @Sendable (ChatID) async throws -> Void,
        refreshAvatar: @escaping @MainActor @Sendable (ChatID) async -> Void,
        setGroups: @escaping @MainActor @Sendable (ChatID, [String]) async throws -> Void = { _, _ in }
    ) {
        (self.contacts, self.requests, self.changes, self.rename) = (contacts, requests, changes, rename)
        (self.requestSubscription, self.setSharing, self.setBlocked) = (requestSubscription, setSharing, setBlocked)
        (self.remove, self.refreshAvatar, self.setGroups) = (remove, refreshAvatar, setGroups)
    }
}
