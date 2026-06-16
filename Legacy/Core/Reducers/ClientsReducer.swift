import another_xmpp_swift
import Foundation

enum ClientsReducer {
    static func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .clients(.attachClient(let bareJid)):
            do {
                // get account
                let account = getAccount(state: state, for: bareJid)
                guard let account else {
                    #if DEBUG
                        print("Account not found for jid: \(bareJid)")
                    #endif
                    throw AppError.clientsError(.clientNotFound)
                }

                // get path for omemo db
                let paths = try? DBHelpers.pathsForJid(account.bareJidStr)
                guard let paths else {
                    #if DEBUG
                        print("Cant create omemo db path for jid: \(bareJid)")
                    #endif
                    return .none
                }

                // TODO: HIGHLY UNSECURE! Add proper key generation here
                // Generate keys
                let opKey = "1234567890"
                let omemoKey = "0987654321"

                // create client
                let clientConfig = await another_xmpp_swift.ClientConfig(
                    jidStr: bareJid,
                    dbPaths: .init(
                        oprationalDbPath: paths.0,
                        operationalDbKey: opKey,
                        omemoDbPath: paths.1,
                        omemoDbKey: omemoKey
                    ),
                    userAgent: .init(
                        uuid: UUID().uuidString,
                        software: "another.im-ios",
                        device: "ios"
                    ),
                    logger: env.logger.scoped("xmpp", nil)
                )
                let client = another_xmpp_swift.createXMPPClient(config: clientConfig)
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
            // get client
            guard let client = await env.clients.first(where: { $0.key == bareJid })?.value else {
                #if DEBUG
                    print("Client not found for jid: \(bareJid)")
                #endif
                return .none
            }

            // get account for credentials
            let account = getAccount(state: state, for: bareJid)
            guard let account else {
                #if DEBUG
                    print("Account not found for jid: \(bareJid)")
                #endif
                return .none
            }
            Task.detached(priority: .background) {
                if state.registration.registrationStep != .idle {
                    await client.dispatch(.connection(.startRegistration))
                } else {
                    await client.dispatch(.connection(.startLogin(pass: account.password)))
                }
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

        case .clients(.clientEventReceived(let bareJid, let event)):
            switch event {
            case .connection(.error(.connectionError)):
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    await appStore.send(.clients(.clientSend(bareJid: bareJid, action: .connection(.reconnect))))
                }
                return .none

            default:
                return .none
            }

        default:
            return .none
        }
    }

    static func getAccount(state: AppState, for bareJid: String) -> Account? {
        if state.login.step == .inProgress, state.login.preparedAccount?.bareJidStr == bareJid {
            return state.login.preparedAccount
        } else if state.registration.registrationStep == .inProgress {
            return state.registration.preparedAccount
        } else {
            return state.accounts.list.first(where: { $0.bareJidStr == bareJid })
        }
    }
}
