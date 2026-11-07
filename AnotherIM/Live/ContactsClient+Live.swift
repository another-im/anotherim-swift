import AnotherModels
import Foundation

extension ContactsClient {
    /// The contacts tab over the clients New Chat and the details already
    /// are: one reading of a roster and its presences, one way to write to it.
    @MainActor
    static func live(_ env: AppEnvironment, compose: ComposeClient, details: ChatDetailsClient) -> ContactsClient {
        ContactsClient(
            // ponytail: every change reads every roster again, a `presence get`
            // per contact (`ComposeClient.live`); a big roster wants rows patched by the event.
            contacts: {
                var rosters: [AccountContacts] = []
                for account in try await compose.accounts() {
                    rosters.append(AccountContacts(account: account.jid, contacts: try await compose.contacts(account.jid)))
                }
                return rosters
            },
            requests: compose.requests,
            changes: {
                // The newest only: a burst of presences is one more reading, not one each.
                AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
                    let task = Task { @MainActor in
                        guard let runtime = try? env.xmppRuntime() else { return continuation.finish() }
                        for await event in await runtime.events() {
                            switch event.kind {
                            case .rosterChanged, .rosterSubscribe, .presenceChanged, .blockingChanged, .connectionState, .accountAdded, .accountEnabled, .accountDisabled, .accountRemoved:
                                continuation.yield()

                            default:
                                continue
                            }
                        }
                        continuation.finish()
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            },
            rename: details.rename,
            requestSubscription: details.requestSubscription,
            setSharing: details.setSharing,
            setBlocked: details.setBlocked,
            remove: details.removeContact,
            refreshAvatar: details.refreshAvatar,
            // `roster item` keeps what it is not given: the groups alone leave the name.
            setGroups: { contact, groups in await (try? env.api())?.backend.notify(TackyWire.Roster.item(acc: contact.account, jid: contact.jid, groups: groups)) }
        )
    }
}
