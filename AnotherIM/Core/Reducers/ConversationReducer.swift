import another_tca_swift
import another_xmpp_swift
import Foundation

enum ConversationReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .conversationsList(.openConversation(let id)):
            newState.conversation.current = state.conversationsList.list.first { $0.id == id }

        case .conversation(.fetchMessagesPage(_, let query)):
            if case .before(let key, _) = query {
                newState.conversation.lastBackwardRequested = key
                newState.conversation.lastForwardRequested = nil
                newState.conversation.lastVisibleMaxMessageKey = key
            }
            if case .after(let key, _) = query {
                newState.conversation.lastBackwardRequested = nil
                newState.conversation.lastForwardRequested = key
                newState.conversation.lastVisibleMaxMessageKey = key
            }
            newState.conversation.pageQueryStatus = .fetching

        case .conversation(.messagesPageFetched(_, let page)):
            newState.conversation.pageQueryStatus = .idle
            newState.conversation.messagesPage = page

        case .conversation(.sendVisibleRange(_, let range)):
            newState.conversation.lastVisibleMaxMessageKey = range.maxKey
            newState.conversation.lastVisibleMinMessageKey = range.minKey

        case .conversationsList(.fetched(let conversations)):
            if let current = state.conversation.current, let conv = conversations.first(where: { $0.id == current.id }) {
                newState.conversation.current = conv
            }

        case .conversation(.clearCurrent):
            newState.conversation = ConversationState()

        default:
            break
        }
        return newState
    }

    static func middleware(state: AppState, action: AppAction, env _: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .clients(.clientAttached(let bareJid)):
            return .just(.clients(.clientSend(bareJid: bareJid, action: .conversations(.fetchAll))))

        case .conversationsList(.openConversation(let id)):
            let query = another_xmpp_swift.MessagesPage.Query.latest(limit: Const.messagesPageSize)
            return .just(.conversation(.fetchMessagesPage(conversationId: id, query: query)))

        case .conversation(.fetchMessagesPage(let conversationId, let query)):
            // TODO: fix this with account selection
            return .just(.clients(.clientSend(bareJid: state.accounts.list.first?.bareJidStr ?? "", action: .messages(.getPage(dialogId: conversationId, query: query)))))

        case .clients(.clientEventReceived(_, let event)):
            switch event {
            case .messages(.pageFetched(let dialogId, let page)):
                let currentPage = state.conversation.messagesPage
                let newPage = currentPage.merge(with: page)

                // for future use ((
                // if state.conversation.lastBackwardRequested != nil {
                //     newPage = newPage.trimNewest(capacity: Const.messagesPageSize * 2)
                // } else if state.conversation.lastForwardRequested != nil {
                //     newPage = newPage.trimOldest(capacity: Const.messagesPageSize * 2)
                // }

                // default case, just merge
                return .just(.conversation(.messagesPageFetched(conversationId: dialogId, page: newPage)))

            case .messages(.pagePartiallyUpdated(let dialogId, let updates)):
                guard dialogId == state.conversation.current?.id else { return .none }
                var newPage = state.conversation.messagesPage
                if state.conversation.lastVisibleMaxMessageKey == newPage.messages.last?.pageKey {
                    newPage = newPage.append(updates)
                } else {
                    newPage = newPage.markHasAfter(true)
                }
                return .just(.conversation(.messagesPageFetched(conversationId: dialogId, page: newPage)))

            default:
                return .none
            }

        case .conversation(.processVisibleRange(let conversationId, let range)):
            let currentPage = state.conversation.messagesPage
            // let minIndex = currentPage.messages.firstIndex { $0.pageKey == range.minKey }
            // let maxIndex = currentPage.messages.firstIndex { $0.pageKey == range.maxKey }
            let isBusy = state.conversation.pageQueryStatus == .fetching

            // load backward if needed
            if range.minKey == currentPage.messages.first?.pageKey, !isBusy, currentPage.hasBefore {
                return .just(.conversation(.fetchMessagesPage(
                    conversationId: conversationId,
                    query: .before(
                        id: range.minKey,
                        limit: Const.messagesPageSize
                    )
                )))
            }

            // load forward if needed
            if range.maxKey == currentPage.messages.last?.pageKey {
                return .just(.conversation(.fetchMessagesPage(
                    conversationId: conversationId,
                    query: .after(
                        id: range.maxKey,
                        limit: Const.messagesPageSize
                    )
                )))
            }

            // // otherwise, just send visible range for sticking
            return .just(.conversation(.sendVisibleRange(dialog: conversationId, range: range)))

        case .conversation(.sendVisibleRange(let dialog, let range)):
            return .just(.clients(.clientSend(bareJid: state.accounts.list.first?.bareJidStr ?? "", action: .messages(.setVisibleRange(dialog: dialog, range: range)))))

        case .conversation(.sendText(let text)):
            guard let conversation = state.conversation.current else { return .none }
            return .just(.clients(.clientSend(
                bareJid: state.accounts.list.first?.bareJidStr ?? "",
                action: .messages(.sendMessage(dialogId: conversation.id, text: text)
                )
            )))

        case .conversation(.messagesPageFetched(let dialogId, let page)):
            if state.conversation.lastVisibleMinMessageKey == page.messages.first?.pageKey {
                if let key = page.messages.first?.pageKey {
                    return .just(.conversation(.fetchMessagesPage(
                        conversationId: dialogId,
                        query: .before(id: key, limit: Const.messagesPageSize)
                    )))
                }
            }
            return .none

        default:
            return .none
        }
    }
}
