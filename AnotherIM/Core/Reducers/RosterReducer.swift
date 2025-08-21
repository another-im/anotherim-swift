import another_tca_swift
import Foundation

enum RosterReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .clients(.clientDetached(let bareJid)):
            newState.roster.items.removeValue(forKey: bareJid)

        case .roster(.fetchedStored(let bareJid, let items)):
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

    static func middleware(state: AppState, action: AppAction, env _: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .clients(.clientAttached(let bareJid)):
            return .just(.roster(.fetchStored(for: bareJid)))

        case .roster(.fetchStored(let bareJid)):
            return .just(.clients(.clientSend(bareJid: bareJid, action: .contacts(.getAll))))

        case .roster(.addContact(let owner, let jid)):
            return .just(.clients(.clientSend(bareJid: owner, action: .contacts(.add(jid: jid)))))

        case .roster(.removeContact(let owner, let jid)):
            return .just(.clients(.clientSend(bareJid: owner, action: .contacts(.remove(jid: jid)))))

        case .clients(.clientEventReceived(let bareJid, let event)):
            switch event {
            case .contact(.error), .connection(.error):
                if state.roster.changeStep == .inProgress {
                    return .just(.roster(.rosterChangingError(owner: bareJid)))
                } else {
                    return .none
                }

            case .contact(.listUpdated(let items)):
                return .just(.roster(.fetchedStored(for: bareJid, items: items)))

            default:
                return .none
            }

        case .roster(.fetchedStored(let bareJid, _)):
            if state.roster.changeStep == .inProgress {
                try? await Task.sleep(nanoseconds: 1_000_000_000) // fake delay for better UX
                return .just(.roster(.rosterChangingDone(owner: bareJid)))
            } else {
                return .none
            }

        default:
            return .none
        }
    }
}
