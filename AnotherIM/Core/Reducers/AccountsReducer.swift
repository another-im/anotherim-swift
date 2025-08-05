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

        default:
            break
        }
        return newState
    }

    static func middleware(state _: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .accounts(.loadFromStorage):
            let accounts = await env.storage.loadAccounts()
            return .just(.accounts(.loadedFromStorage(accounts)))

        case .addAccount(.addAccountDone(let jid)):
            await env.storage.saveAccount(.init(bareJidStr: jid, isActive: true))
            return .just(.accounts(.loadFromStorage))

        default:
            return .none
        }
    }
}
