import another_tca_swift
import Foundation

enum LoginReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .login(.tryLogin):
            newState.login.step = .inProgress
            newState.login.preparedAccount = nil

        case .login(.accountPrepared(let account)):
            newState.login.step = .inProgress
            newState.login.preparedAccount = account

        case .login(.loginDone):
            newState.login.step = .done
            newState.login.preparedAccount = nil

        case .login(.resetStep):
            newState.login.step = .done
            newState.login.preparedAccount = nil

        case .login(.loginFailed):
            newState.login.step = .failure
            newState.login.preparedAccount = nil

        default:
            break
        }
        return newState
    }

    static func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .login(.tryLogin(let jid, let pass)):
            return .just(.login(.prepareAccount(jid: jid, pass: pass)))

        case .login(.prepareAccount(let jid, let pass)):
            let preparedAccount = Account(
                bareJidStr: jid,
                password: pass,
                isActive: true,
                isSelected: true
            )
            return .just(.login(.accountPrepared(preparedAccount)))

        case .login(.accountPrepared(let account)):
            return .just(.clients(.attachClient(bareJid: account.bareJidStr)))

        case .clients(.clientEventReceived(let jid, let event)):
            guard jid == state.login.preparedAccount?.bareJidStr else { return .none }
            guard state.login.step == .inProgress else { return .none }
            switch event {
            case .connection(.error):
                return .just(.login(.loginFailed(jid: jid)))

            case .connection(.connected):
                do {
                    guard let account = state.login.preparedAccount else {
                        throw AppError.accountsError(.accountNotFound)
                    }
                    try await env.accountsDB?.addAccount(
                        bareJid: account.bareJidStr,
                        password: account.password
                    )
                    return .just(.login(.loginDone))
                } catch {
                    #if DEBUG
                        print("Failed to prepare adding \(jid): \(error)")
                    #endif
                    return .just(.login(.loginFailed(jid: jid)))
                }

            default:
                return .none
            }

        case .login(.loginFailed(let jid)):
            do {
                let paths = try DBHelpers.pathsForJid(jid)
                await env.logger.log("accounts.reducer", .warn, "Remove operational and omemo dbs for invalid login \(jid)", nil, nil)
                try DBHelpers.deleteDB(name: paths.0.lastPathComponent)
                try DBHelpers.deleteDB(name: paths.1.lastPathComponent)
            } catch {
                await env.logger.log("accounts.reducer", .error, "Fatal error. Failed to remove DBs for \(jid): \(error)", nil, nil)
            }
            return .just(.clients(.detachClient(bareJid: jid)))

        case .login(.loginDone):
            return .just(.accounts(.loadFromStorage))

        default:
            return .none
        }
    }
}
