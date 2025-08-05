import another_xmpp_swift
import Foundation

final class ClientsReducer: @unchecked Sendable {
    private var clients: [String: another_xmpp_swift.ClientProto] = [:]

    func middleware(state _: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .accounts(.loadedFromStorage(let accounts)):
            var actions: [AppAction] = []

            // get diffs and enabled/disabled accounts jids
            let activeJids = Set(accounts.filter { $0.isActive }.map { $0.bareJidStr })
            let disabledJids = Set(accounts.filter { !$0.isActive }.map { $0.bareJidStr })
            let existingJids = Set(clients.keys)

            // sort outs jids
            let jidsToRemove = existingJids.subtracting(activeJids)
            let jidsToAdd = activeJids.subtracting(existingJids)
            let jidsToDisable = existingJids.intersection(disabledJids)

            // create seq with addings/removings
            actions.append(contentsOf: jidsToAdd.map { .clients(.attachClient(bareJid: $0)) })
            actions.append(contentsOf: jidsToRemove.map { .clients(.detachClient(bareJid: $0)) })
            actions.append(contentsOf: jidsToDisable.map { .clients(.detachClient(bareJid: $0)) })

            // send actions only if there are any
            return actions.isEmpty ? .none : .seq(actions)

        case .clients(.attachClient(let bareJid)):
            let client = another_xmpp_swift.createXMPPClient(
                jidStr: bareJid,
                storage: env.storage,
                userAgent: .init(
                    uuid: UUID().uuidString,
                    software: "another.im-ios",
                    device: "ios"
                )
            )
            guard let client else { return .none }
            clients[bareJid] = client
            return .just(.clients(.clientAttached(bareJid: bareJid)))

        case .clients(.clientAttached(let bareJid)):
            guard let client = clients.first(where: { $0.key == bareJid })?.value else {
                print("Client not found for jid: \(bareJid)")
                return .none
            }
            Task.detached(priority: .background) {
                await client.dispatch(.connect)
            }
            return client.events.map { event in
                .clients(.clientEventReceived(bareJid: client.bareJid, event: event))
            }

        case .clients(.detachClient(let bareJid)):
            guard let client = clients.first(where: { $0.key == bareJid })?.value else {
                print("Client not found for jid: \(bareJid)")
                return .none
            }
            await client.dispatch(.disconnect)
            clients.removeValue(forKey: bareJid)
            return .none

        case .clients(.clientDetached(let bareJid)):
            print("Client detached: \(bareJid)")
            return .none

        case .clients(.clientSend(let bareJid, let action)):
            guard let client = clients.first(where: { $0.key == bareJid })?.value else {
                print("Client not found for jid: \(bareJid)")
                return .none
            }
            Task.detached(priority: .background) {
                await client.dispatch(action)
            }
            return .none

        default:
            return .none
        }
    }
}
