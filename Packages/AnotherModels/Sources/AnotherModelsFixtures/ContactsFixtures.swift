import AnotherModels
import Foundation

private struct ContactsRefusal: LocalizedError {
    let errorDescription: String?
}

extension ContactsClient {
    /// `rosters` (by default `Fixtures.contacts` on the first account) and
    /// `requests` in memory; each write changes them and ticks `changes`.
    /// A write to an address on `.invalid` is refused.
    @MainActor
    public static func fixture(
        rosters: [AccountContacts] = [AccountContacts(account: Fixtures.account, contacts: Fixtures.contacts)],
        requests: [ContactRequest] = Fixtures.requests
    ) -> ContactsClient {
        final class Store: @unchecked Sendable {
            var rosters: [AccountContacts]
            var requests: [ContactRequest]
            let ticks = AsyncStream.makeStream(of: Void.self)

            init(rosters: [AccountContacts], requests: [ContactRequest]) {
                (self.rosters, self.requests) = (rosters, requests)
            }

            /// `edit` on the account's roster holding `contact`, then a tick.
            func change(_ contact: ChatID, _ edit: (inout [Contact]) -> Void) throws {
                if contact.jid.hasSuffix(".invalid") { throw ContactsRefusal(errorDescription: "Remote server not found") }
                for index in rosters.indices where rosters[index].account == contact.account {
                    edit(&rosters[index].contacts)
                }
                ticks.continuation.yield()
            }

            func change(_ contact: ChatID, person edit: (inout Contact) -> Void) throws {
                try change(contact) { roster in
                    for slot in roster.indices where roster[slot].jid == contact.jid { edit(&roster[slot]) }
                }
            }
        }
        let store = Store(rosters: rosters, requests: requests)
        return ContactsClient(
            contacts: { store.rosters },
            requests: { store.requests },
            changes: { store.ticks.stream },
            rename: { contact, name in try store.change(contact, person: { $0.name = name.isEmpty ? $0.jid : name }) },
            requestSubscription: { contact in try store.change(contact, person: { $0.requested = true }) },
            setSharing: { contact, shared in
                store.requests.removeAll { $0.id == contact }
                try store.change(contact, person: { person in
                    switch (person.subscription, shared) {
                    case (.none, true): person.subscription = .weShare
                    case (.theyShare, true): person.subscription = .mutual
                    case (.weShare, false): person.subscription = .none
                    case (.mutual, false): person.subscription = .theyShare
                    default: break
                    }
                })
            },
            setBlocked: { contact, blocked in try store.change(contact, person: { $0.blocked = blocked }) },
            remove: { contact in try store.change(contact) { $0.removeAll { $0.jid == contact.jid } } },
            refreshAvatar: { _ in }
        )
    }
}
