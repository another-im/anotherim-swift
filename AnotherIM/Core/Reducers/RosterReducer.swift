import another_tca_swift
import Foundation

enum RosterReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .clients(.clientDetached(let bareJid)):
            newState.roster.items.removeValue(forKey: bareJid)

        case .roster(.fetchedFromDb(let bareJid, let items)):
            newState.roster.items[bareJid] = items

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

    static func middleware(state _: AppState, action: AppAction, env _: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .clients(.clientAttached(let bareJid)):
            return .just(.roster(.fetchFromDb(for: bareJid)))

        // case .roster(.fetchFromDb(let bareJid)):
        //     let isAccountActive = state.accounts.list
        //         .first(where: { $0.bareJidStr == bareJid })?.isActive ?? false
        //     if !isAccountActive {
        //         // if account is not active, we don't need to update roster
        //         return .none
        //     }
        //     var items = await env.clientsDBs[bareJid]?.getRoster() ?? []
        //     items.sort {
        //         let name0 = $0.name ?? ($0.jid ?? "")
        //         let name1 = $1.name ?? ($1.jid ?? "")
        //         return ($0.owner, name0) < ($1.owner, name1)
        //     }
        //     return .just(.roster(.fetchedFromDb(for: bareJid, items: items)))
        //
        // case .roster(.addContact(let owner, let jid)):
        //     return .just(.clients(.clientSend(bareJid: owner, action: .contacts(.add(jid: jid)))))
        //
        // case .roster(.removeContact(let owner, let jid)):
        //     return .just(.clients(.clientSend(bareJid: owner, action: .contacts(.remove(jid: jid)))))
        //
        // case .clients(.clientEventReceived(let bareJid, let event)):
        //     switch event {
        //     case .contact(.error), .connection(.error):
        //         if state.roster.changeStep == .inProgress {
        //             return .just(.roster(.rosterChangingError(owner: bareJid)))
        //         } else {
        //             return .none
        //         }
        //
        //     case .contact(.listUpdated):
        //         try? await Task.sleep(nanoseconds: 1_000_000_000) // fake delay for better UX
        //         return .just(.roster(.rosterChangingDone(owner: bareJid)))
        //
        //     default:
        //         return .none
        //     }

        case .roster(.rosterChangingDone(let owner)):
            return .just(.roster(.fetchFromDb(for: owner)))

        default:
            return .none
        }
    }
}
