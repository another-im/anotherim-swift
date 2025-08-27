import another_tca_swift
import another_xmpp_swift
import Foundation

enum ConversationReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .conversationsList(.openConversation(let id)):
            newState.conversation.current = state.conversationsList.list.first { $0.id == id }

        case .conversation(.fetchMessagesPage):
            newState.conversation.pageQueryStatus = .fetching

        case .conversation(.messagesPageFetched(_, let page)):
            newState.conversation.pageQueryStatus = .idle
            newState.conversation.messagesPage = page

        default:
            break
        }
        return newState
    }

    static func middleware(state: AppState, action: AppAction, env _: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .conversationsList(.openConversation(let id)):
            let query = another_xmpp_swift.MessagesPage.Query.latest(limit: Const.messagesPageSize)
            return .just(.conversation(.fetchMessagesPage(conversationId: id, query: query)))

        case .conversation(.fetchMessagesPage(let conversationId, let query)):
            // TODO: fix this with account selection
            return .just(.clients(.clientSend(bareJid: state.accounts.list.first?.bareJidStr ?? "", action: .messages(.getPage(dialogId: conversationId, query: query)))))

        case .clients(.clientEventReceived(let jid, let event)):
            switch event {
            case .messages(.pageFetched(let dialogId, let page)):
                return .just(.conversation(.messagesPageFetched(conversationId: dialogId, page: page)))

            default:
                return .none
            }

        case .conversation(.setVisibleRange(let dialog, let range)):
            return .just(.clients(.clientSend(bareJid: state.accounts.list.first?.bareJidStr ?? "", action: .messages(.setVisibleRange(dialog: dialog, range: range)))))

        default:
            return .none
        }
    }
}
