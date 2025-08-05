import another_tca_swift
import Foundation

enum RosterReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .roster(.setRosters(let items)):
            newState.roster.items = items

        case .roster(.addContact), .roster(.removeContact):
            newState.roster.changeStep = .inProgress

        case .roster(.rosterChangingDone):
            newState.roster.changeStep = .done

        case .roster(.rosterChangingError):
            newState.roster.changeStep = .failure

        case .roster(.resetStep):
            newState.roster.changeStep = .idle

        default:
            break
        }
        return newState
    }

    static func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .accounts(.loadedFromStorage(let accounts)):
            let jids = accounts
                .filter { $0.isActive }
                .map { $0.bareJidStr }
            if jids.isEmpty {
                return .none
            } else {
                return .seq(jids.map { .roster(.loadFromStorageFor(bareJid: $0)) })
            }

        case .clients(.clientEventReceived(let bareJid, let event)):
            switch event {
            case .contactsUpdated:
                return .just(.roster(.loadFromStorageFor(bareJid: bareJid)))

            case .contactAdded, .contactRemoved:
                return .just(.roster(.rosterChangingDone))

            case .error(.connectionError), .error(.processingError):
                if state.roster.changeStep == .inProgress {
                    return .just(.roster(.rosterChangingError))
                } else {
                    return .none
                }

            default:
                return .none
            }

        case .roster(.loadFromStorageFor(let bareJid)):
            let items = await env.storage.getRoster(accountBareJid: bareJid)
            return .just(.roster(.loadedFromStorageFor(bareJid: bareJid, items: items)))

        case .roster(.loadedFromStorageFor(let bareJid, let items)):
            return await Task {
                // get filtered items from state and append new
                var newItems = state.roster.items.filter { $0.owner != bareJid }
                newItems.append(contentsOf: items)

                // filter out for accounts which is disabled
                let activeAccounts = state.accounts.list
                    .filter { $0.isActive }
                    .map { $0.bareJidStr }
                newItems = newItems.filter { activeAccounts.contains($0.owner) }

                // sort and return
                newItems.sort {
                    let name0 = $0.name ?? ($0.jid ?? "")
                    let name1 = $1.name ?? ($1.jid ?? "")
                    return ($0.owner, name0) < ($1.owner, name1)
                }
                return .just(.roster(.setRosters(newItems)))
            }.value

        case .roster(.addContact(let owner, let jid)):
            return .just(.clients(.clientSend(bareJid: owner, action: .addContact(jid: jid))))

        case .roster(.removeContact(let owner, let jid)):
            return .just(.clients(.clientSend(bareJid: owner, action: .removeContact(jid: jid))))

        default:
            return .none
        }
    }
}
