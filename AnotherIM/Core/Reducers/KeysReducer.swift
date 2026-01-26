import another_tca_swift
import Foundation

enum KeysReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .keys(.getKeysInfo(let jid)):
            newState.keys.bareJid = jid

        case .keys(.gotKeysInfo(let info)):
            newState.keys.keys = info

        case .keys(.clear):
            newState.keys = .init()

        default:
            break
        }
        return newState
    }

    static func middleware(state: AppState, action: AppAction, env _: AppEnvironment) async -> AsyncStream<AppAction> {
        guard let owner = state.accounts.list.first?.bareJidStr else { return .none }
        switch action {
        case .keys(.getKeysInfo(let jid)):
            return .just(.clients(.clientSend(bareJid: owner, action: .keys(.getKeysInfo(jid)))))

        case .keys(.setKeyTrust(let key)):
            return .just(.clients(.clientSend(bareJid: owner, action: .keys(.updateTrust(key)))))

        case .clients(.clientEventReceived(let bareJid, let event)):
            if bareJid != owner { return .none }
            switch event {
            case .keys(.gotKeys(let keys)):
                return .just(.keys(.gotKeysInfo(info: keys)))

            default:
                return .none
            }

        default:
            return .none
        }
    }
}
