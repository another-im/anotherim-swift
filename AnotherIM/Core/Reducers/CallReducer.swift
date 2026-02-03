import another_tca_swift
import Foundation

enum CallReducer: Sendable {
    static func reduce(state: AppState, action _: AppAction) -> AppState {
        state
    }

    static func middleware(state: AppState, action: AppAction, env _: AppEnvironment) async -> AsyncStream<AppAction> {
        guard let owner = state.accounts.list.first?.bareJidStr else { return .none }
        switch action {
        case .call(.startCall(let jid, let medium)):
            return .just(.clients(.clientSend(bareJid: owner, action: .call(.startCall(jid, medium)))))

        default:
            return .none
        }
    }
}
