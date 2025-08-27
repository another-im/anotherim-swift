import another_tca_swift
import Foundation

enum ConversationReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .conversationsList(.openConversation(let id)):
            newState.conversation.conversation = state.conversationsList.list.first { $0.id == id }

        default:
            break
        }
        return newState
    }

    static func middleware(state _: AppState, action: AppAction, env _: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .conversationsList(.openConversation(let id)):
            return .just(.conversation(.fetchMessages(conversationId: id)))

        default:
            return .none
        }
    }
}
