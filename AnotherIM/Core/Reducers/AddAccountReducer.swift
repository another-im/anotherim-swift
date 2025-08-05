enum AddAccountReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .addAccount(.addWithLogin(let jid, _)):
            newState.addAccount.step = .inProgress
            newState.addAccount.jidStr = jid

        case .addAccount(.addAccountDone), .addAccount(.resetStep):
            newState.addAccount.step = .done
            newState.addAccount.jidStr = ""

        case .addAccount(.addAccountFailed(let jid)):
            newState.addAccount.step = .failure
            newState.addAccount.jidStr = jid

        default:
            break
        }
        return newState
    }

    static func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .addAccount(.addWithLogin(let jid, let pass)):
            await env.storage.storePassword(password: pass, for: jid)
            return .just(.clients(.attachClient(bareJid: jid)))

        case .clients(.clientEventReceived(let jid, let event)):
            guard jid == state.addAccount.jidStr else { return .none }
            guard state.addAccount.step == .inProgress else { return .none }
            switch event {
            case .error:
                return .just(.addAccount(.addAccountFailed(jid)))

            case .connected:
                return .just(.addAccount(.addAccountDone(jid)))

            default:
                return .none
            }

        default:
            return .none
        }
    }
}
