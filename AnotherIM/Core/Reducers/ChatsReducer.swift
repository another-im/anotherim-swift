import another_tca_swift
import Foundation

enum ChatsReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .chats(.fetched(let messages)):
            newState.chats.list = messages

        default:
            break
        }
        return newState
    }

    static func middleware(state _: AppState, action: AppAction, env _: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .chats(.fetch):
            // let actions: [AppAction] = await env.clients.map {
            //     .clients(.clientSend(bareJid: $0.key, action: .messaging(.getChats)))
            // }
            // return .seq(actions)
            return .none

        case .clients(.clientEventReceived(let jid, let event)):
            return .none
            // switch event {
            // case .conversation(.lastChatsMessagesUpdated(let messages)):
            //     return .just(.chats(.fetched(messages)))
            //
            // default:
            //     return .none
            // }

        default:
            return .none
        }
    }
}
