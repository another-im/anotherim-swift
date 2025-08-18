import another_tca_swift
import Foundation

enum AccountsReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .accounts(.loadedFromStorage(let accounts)):
            newState.accounts.list = accounts
            if accounts.isEmpty {
                newState.accounts.accountsAvailability = .noAccounts
            } else if accounts.allSatisfy({ !$0.isActive }) {
                newState.accounts.accountsAvailability = .allDisabled
            } else {
                newState.accounts.accountsAvailability = .someEnabled
            }

        case .accounts(.addAction(.accountPrepared(let account))):
            newState.accounts.addAccountStep = .inProgress
            newState.accounts.addAccountPrepared = account

        case .accounts(.addAction(.addAccountDone)):
            if let prepared = state.accounts.addAccountPrepared {
                newState.accounts.list.append(prepared)
                if newState.accounts.accountsAvailability == .noAccounts {
                    newState.accounts.accountsAvailability = .someEnabled
                } else if newState.accounts.accountsAvailability == .allDisabled {
                    newState.accounts.accountsAvailability = .someEnabled
                }
            }
            newState.accounts.addAccountStep = .done
            newState.accounts.addAccountPrepared = nil

        case .accounts(.addAction(.resetStep)):
            newState.accounts.addAccountStep = .done
            newState.accounts.addAccountPrepared = nil

        case .accounts(.addAction(.addAccountFailed)):
            newState.accounts.addAccountStep = .failure
            newState.accounts.addAccountPrepared = nil

        default:
            break
        }
        return newState
    }

    static func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .accounts(.loadFromStorage):
            let accounts = (try? await env.accountsDB?.getAccounts()) ?? []
            return .just(.accounts(.loadedFromStorage(accounts)))

        case .accounts(.addAction(.addWithLogin(let jid, let pass))):
            // TODO: HIGHLY UNSECURE! Add proper key generation here
            // Generate keys
            let opKey = UUID().uuidString
            let omemoKey = UUID().uuidString

            let preparedAccount = Account(
                bareJidStr: jid,
                password: pass,
                isActive: true,
                opKey: opKey,
                omemoDbKey: omemoKey
            )
            return .just(.accounts((.addAction(.accountPrepared(preparedAccount)))))

        case .accounts(.addAction(.accountPrepared(let account))):
            return .just(.clients(.attachClient(bareJid: account.bareJidStr)))

        case .clients(.clientEventReceived(let jid, let event)):
            guard jid == state.accounts.addAccountPrepared?.bareJidStr else { return .none }
            guard state.accounts.addAccountStep == .inProgress else { return .none }
            switch event {
            case .connection(.error):
                return .just(.accounts(.addAction(.addAccountFailed(jid))))

            case .connection(.connected):
                do {
                    guard let account = state.accounts.addAccountPrepared else {
                        throw AppError.accountsError(.accountNotFound)
                    }
                    try await env.accountsDB?.addAccount(
                        bareJid: account.bareJidStr,
                        password: account.password,
                        opKey: account.opKey,
                        omemoDbKey: account.omemoDbKey
                    )
                    return .just(.accounts(.addAction(.addAccountDone(account))))
                } catch {
                    #if DEBUG
                        print("Failed to prepare adding \(jid): \(error)")
                    #endif
                    return .just(.accounts(.addAction(.addAccountFailed(jid))))
                }

            default:
                return .none
            }

        case .accounts(.addAction(.addAccountFailed(let jid))):
            do {
                await env.removeClientDb(jid)

                await env.logger.log("accounts.reducer", .warn, "Remove client db for invalid account \(jid)", nil, nil)
                try DBHelpers.deleteDB(name: jid)

                let omemoDbName = try DBHelpers.omemoPathForJid(jid).lastPathComponent
                await env.logger.log("accounts.reducer", .warn, "Remove omemo db for invalid account \(omemoDbName)", nil, nil)
                try DBHelpers.deleteDB(name: omemoDbName)
            } catch {
                await env.logger.log("accounts.reducer", .error, "Fatal error. Failed to remove DBs for \(jid): \(error)", nil, nil)
            }
            return .just(.clients(.detachClient(bareJid: jid)))

        default:
            return .none
        }
    }
}
