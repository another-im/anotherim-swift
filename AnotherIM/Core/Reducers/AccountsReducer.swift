import another_tca_swift
import Foundation

enum AccountsReducer {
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

        case .registration(.registrationDone):
            newState.accounts.accountsAvailability = .someEnabled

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

        case .accounts(.changeAvailability(let jid, let isActive)):
            guard let db = await env.accountsDB else { return .none }

            do {
                try await db.makeAccountActive(jid, isActive)
            } catch {
                return .none
            }
            let updated = (try? await db.getAccounts()) ?? []

            return .just(.accounts(.loadedFromStorage(updated)))

        case .registration(.registrationDone(let jid)):
            guard let acc = state.accounts.list.first(where: { $0.bareJidStr == jid }) else {
                return .none
            }
            try? await env.accountsDB?.addAccount(bareJid: acc.bareJidStr, password: acc.password)
            try? await env.accountsDB?.makeAccountActive(acc.bareJidStr, true)
            try? await env.accountsDB?.markSelected(acc.bareJidStr)
            return .just(.accounts(.loadFromStorage))

        case .accounts(.reconnectAll):
            let activeClients = await env.clients.map { $0.value }
            for client in activeClients {
                await client.dispatch(.connection(.reconnect))
            }
            return .none

        case .accounts(.disconnectAll):
            let activeClients = await env.clients.map { $0.value }
            for client in activeClients {
                await client.dispatch(.connection(.disconnect))
            }
            return .none

        default:
            return .none
        }
    }
}
