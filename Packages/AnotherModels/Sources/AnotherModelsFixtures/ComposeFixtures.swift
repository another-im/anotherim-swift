import AnotherModels
import Foundation

extension Fixtures {
    /// Two people asking to be contacts, on the first account.
    public static let requests: [ContactRequest] = [
        ContactRequest(account: account, jid: "carol@example.net", nick: "Carol"),
        ContactRequest(account: account, jid: "stranger@example.com")
    ]

    /// What the fixture's conference service lists.
    public static let listedRooms: [ListedRoom] = [
        ListedRoom(jid: "hiking@conference.example.org", name: "Hiking club", occupants: 14),
        ListedRoom(jid: "lobby@conference.example.org", name: "Lobby", occupants: 3),
        ListedRoom(jid: "quiet@conference.example.org")
    ]
}

private struct ComposeRefusal: LocalizedError {
    let errorDescription: String?
}

extension ComposeClient {
    /// `Fixtures.contacts` and `Fixtures.chats` in memory. Any address on
    /// `.invalid` has no server; `taken@conference.example.org` is someone
    /// else's room; requests answered go away.
    @MainActor
    public static func fixture() -> ComposeClient {
        final class Store: @unchecked Sendable {
            var contacts = Fixtures.contacts
            var requests = Fixtures.requests
            let ticks = AsyncStream.makeStream(of: Void.self)
        }
        let store = Store()
        func noServer(_ jid: String) -> Bool { jid.hasSuffix(".invalid") }
        return ComposeClient(
            accounts: { Fixtures.accounts },
            contacts: { _ in store.contacts },
            recipients: { _ in
                let chats = Fixtures.chats.filter { !$0.invited }.map { Recipient(id: $0.id, title: $0.title, isRoom: $0.isRoom) }
                let known = Set(chats.map(\.id.jid))
                return chats + store.contacts.filter { !known.contains($0.jid) }.map {
                    Recipient(id: ChatID(account: Fixtures.account, jid: $0.jid), title: $0.name)
                }
            },
            lookup: { _, jid in
                if noServer(jid) { throw ComposeRefusal(errorDescription: "Remote server not found") }
                return store.contacts.first { $0.jid == jid }?.name
            },
            addContact: { _, jid, name in
                if noServer(jid) { throw ComposeRefusal(errorDescription: "Remote server not found") }
                store.contacts.append(Contact(jid: jid, name: name.isEmpty ? jid : name, subscription: .none, requested: true))
            },
            defaultNick: { _ in "Me" },
            defaultService: { account in "conference." + (account.split(separator: "@").last.map(String.init) ?? account) },
            roomPreview: { _, room in
                Fixtures.listedRooms.first { $0.jid == room }.map {
                    RoomPreview(jid: $0.jid, name: $0.name, description: "Weekend walks and the gear for them.", occupants: $0.occupants, archived: true)
                }
            },
            discoverRooms: { _, service in
                if noServer(service) { throw ComposeRefusal(errorDescription: "Remote server not found") }
                return Fixtures.listedRooms
            },
            joinRoom: { _, room, _, _ in
                if room == "taken@conference.example.org" { throw ComposeRefusal(errorDescription: "Membership is required to enter this room") }
            },
            createGroup: { group in
                let local = group.localpart ?? "k3q9x2m7p4a1"
                return CreatedGroup(room: "\(local)@conference.example.org", notes: group.members.contains("mallory@example.org") ? ["mallory@example.org: not allowed"] : [])
            },
            requests: { store.requests },
            requestChanges: { store.ticks.stream },
            answer: { request, _ in
                store.requests.removeAll { $0 == request }
                store.ticks.continuation.yield()
            }
        )
    }
}
