import another_tca_swift
import Foundation

enum ConversationsListReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .conversationsList(.fetched(let conversations)):
            newState.conversationsList.list = conversations

        default:
            break
        }
        return newState
    }

    static func middleware(state _: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .conversationsList(.fetch):
            // TODO: for now it works wrong, use account selector in future
            let actions: [AppAction] = await env.clients.map {
                .clients(.clientSend(bareJid: $0.key, action: .conversations(.fetchAll)))
            }
            return .seq(actions)

        case .clients(.clientEventReceived(let jid, let event)):
            switch event {
            case .conversations(.fetched(let conversations)):
                return .just(.conversationsList(.fetched(conversations)))

            default:
                return .none
            }

        case .conversationsList(.openConversation(let id)):
            return .none

        default:
            return .none
        }
    }
}
