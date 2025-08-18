import another_xmpp_swift
import Foundation

final class ClientsReducer: @unchecked Sendable {
    func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .accounts(.loadedFromStorage(let accounts)):
            var actions: [AppAction] = []

            // get diffs and enabled/disabled accounts jids
            let activeJids = Set(accounts.filter { $0.isActive }.map { $0.bareJidStr })
            let disabledJids = Set(accounts.filter { !$0.isActive }.map { $0.bareJidStr })
            let existingJids = Set(await env.clients.keys)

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
            do {
                // get account
                let account = state.accounts.list.first(where: { $0.bareJidStr == bareJid }) ?? state.accounts.addAccountPrepared
                guard let account else {
                    #if DEBUG
                        print("Account not found for jid: \(bareJid)")
                    #endif
                    throw AppError.clientsError(.clientNotFound)
                }

                // get or create client db
                let logger = await env.logger.scoped("db.client", nil)
                let clientDb = try ClientDB(dbName: account.bareJidStr, pass: account.password, opKey: account.opKey, logger: logger)
                await env.addClientDb(account.bareJidStr, clientDb)

                // get path for omemo db
                let omemoDbPath = try? DBHelpers.omemoPathForJid(account.bareJidStr)
                guard let omemoDbPath else {
                    #if DEBUG
                        print("Cant create omemo db path for jid: \(bareJid)")
                    #endif
                    return .none
                }

                // create client
                let client = await another_xmpp_swift.createXMPPClient(
                    jidStr: bareJid,
                    storage: clientDb,
                    omemoDb: .init(
                        path: omemoDbPath,
                        key: account.omemoDbKey
                    ),
                    userAgent: .init(
                        uuid: UUID().uuidString,
                        software: "another.im-ios",
                        device: "ios"
                    ),
                    logger: env.logger.scoped("xmpp", nil)
                )
                guard let client else {
                    throw AppError.clientsError(.clientNotFound)
                }
                await env.addClient(client)
                return .just(.clients(.clientAttached(bareJid: bareJid)))
            } catch {
                #if DEBUG
                    print("Error attaching client for jid: \(bareJid), error: \(error)")
                #endif
                return .none
            }

        case .clients(.clientAttached(let bareJid)):
            guard let client = await env.clients.first(where: { $0.key == bareJid })?.value else {
                #if DEBUG
                    print("Client not found for jid: \(bareJid)")
                #endif
                return .none
            }
            Task.detached(priority: .background) {
                await client.dispatch(.connection(.connect))
            }
            return client.events.map { event in
                .clients(.clientEventReceived(bareJid: client.bareJid, event: event))
            }

        case .clients(.detachClient(let bareJid)):
            guard let client = await env.clients.first(where: { $0.key == bareJid })?.value else {
                print("Client not found for jid: \(bareJid)")
                return .none
            }
            await client.dispatch(.connection(.disconnect))
            await env.removeClientDb(bareJid)
            await env.removeClient(bareJid)
            return .none

        case .clients(.clientDetached(let bareJid)):
            #if DEBUG
                print("Client detached: \(bareJid)")
            #endif
            return .none

        case .clients(.clientSend(let bareJid, let action)):
            guard let client = await env.clients.first(where: { $0.key == bareJid })?.value else {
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
