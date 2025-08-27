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

        case .clients(.clientEventReceived(_, let event)):
            switch event {
            case .messages(.pageFetched(let dialogId, let page)):
                let currentPage = state.conversation.messagesPage
                var newPage = currentPage.merge(with: page)

                // case when previous messages was loaded
                if
                    currentPage.messages.last?.pageKey == newPage.messages.last?.pageKey,
                    currentPage.messages.first?.pageKey != newPage.messages.first?.pageKey
                {
                    newPage = newPage.trimOldest(capacity: Const.messagesPageSize * 2)
                    return .just(.conversation(.messagesPageFetched(conversationId: dialogId, page: newPage)))
                }

                // case when next messages was loaded
                if
                    currentPage.messages.last?.pageKey != newPage.messages.last?.pageKey,
                    currentPage.messages.first?.pageKey == newPage.messages.first?.pageKey
                {
                    newPage = newPage.trimNewest(capacity: Const.messagesPageSize * 2)
                    return .just(.conversation(.messagesPageFetched(conversationId: dialogId, page: newPage)))
                }

                // default case, just merge
                return .just(.conversation(.messagesPageFetched(conversationId: dialogId, page: newPage)))

                    // if currentPage.messages.first?.pageKey != newPage.messages.first?.pageKey {
                    //     // loaded before, trim to avoid memory issue
                    //     let trimmedPage = newPage.trimNewest(capacity: Const.messagesPageSize * 2)
                    //     return .just(.conversation(.messagesPageFetched(conversationId: dialogId, page: trimmedPage)))
                    // } else if currentPage.messages.last?.pageKey != newPage.messages.last?.pageKey {
                    //     // loaded after, trim to avoid memory issue
                    //     let trimmedPage = newPage.trimOldest(capacity: Const.messagesPageSize * 2)
                    //     return .just(.conversation(.messagesPageFetched(conversationId: dialogId, page: trimmedPage)))
                    // } else {
                    //     return .just(.conversation(.messagesPageFetched(conversationId: dialogId, page: page)))
                    // }

                    // var newPage = page.merge(with: state.conversation.messagesPage)
                    // if page.messages.first?.pageKey != newPage.messages.first?.pageKey {
                    //     // loaded before
                    //     newPage = newPage.trimNewest(capacity: Const.messagesPageSize * 2)
                    // } else if page.messages.last?.pageKey != newPage.messages.last?.pageKey {
                    //     // loaded after
                    //     newPage = newPage.trimOldest(capacity: Const.messagesPageSize * 2)
                    // }

            default:
                return .none
            }

        case .conversation(.processVisibleRange(let conversationId, let range)):
            let currentPage = state.conversation.messagesPage
            let minIndex = currentPage.messages.firstIndex { $0.pageKey == range.minKey }
            let maxIndex = currentPage.messages.firstIndex { $0.pageKey == range.maxKey }
            let isBusy = state.conversation.pageQueryStatus == .fetching

            // load more before if needed
            if
                let minIndex,
                minIndex < Const.messagesPageOverlap,
                currentPage.hasBefore,
                let key = currentPage.messages.first?.pageKey,
                !isBusy
            {
                return .just(.conversation(.fetchMessagesPage(
                    conversationId: conversationId,
                    query: .before(
                        id: key,
                        limit: Const.messagesPageSize
                    )
                )))
            }

            // load more after if needed
            if
                let maxIndex,
                maxIndex >= currentPage.messages.count - Const.messagesPageOverlap - 1,
                currentPage.hasAfter,
                let key = currentPage.messages.last?.pageKey,
                !isBusy
            {
                return .just(.conversation(.fetchMessagesPage(
                    conversationId: conversationId,
                    query: .after(
                        id: key,
                        limit: Const.messagesPageSize
                    )
                )))
            }

            // otherwise, just send visible range for sticking
            return .just(.conversation(.sendVisibleRange(dialog: conversationId, range: range)))

        case .conversation(.sendVisibleRange(let dialog, let range)):
            return .just(.clients(.clientSend(bareJid: state.accounts.list.first?.bareJidStr ?? "", action: .messages(.setVisibleRange(dialog: dialog, range: range)))))

        default:
            return .none
        }
    }
}

// change page
// Task { @MainActor in
//     // before (up)
//     if page.hasBefore, inflightBeforeKey == nil, page.messages.first?.pageKey == minKey {
//         guard lastLoadedBeforeKey != minKey else { return }
//         inflightBeforeKey = minKey
//         await appStore.send(
//             .conversation(
//                 .fetchMessagesPage(
//                     conversationId: conversation.id,
//                     query: .before(id: minKey, limit: Const.messagesPageSize)
//                 )
//             )
//         )
//         lastLoadedBeforeKey = minKey
//         inflightBeforeKey = nil
//     }
//
//     // after (down)
//     if page.hasAfter, inflightAfterKey == nil, page.messages.last?.pageKey == maxKey {
//         guard lastLoadedAfterKey != maxKey else { return }
//         inflightAfterKey = maxKey
//         await appStore.send(
//             .conversation(
//                 .fetchMessagesPage(
//                     conversationId: conversation.id,
//                     query: .after(id: maxKey, limit: Const.messagesPageSize)
//                 )
//             )
//         )
//         lastLoadedAfterKey = maxKey
//         inflightAfterKey = nil
//     }
// }

// =====================================================================

// @State private var lastReportedVisibleEdges: (min: MessagesPage.Key?, max: MessagesPage.Key?)?
// @State private var debounceTask: Task<Void, Never>?
// @State private var inflightBeforeKey: MessagesPage.Key?
// @State private var inflightAfterKey: MessagesPage.Key?
// @State private var lastLoadedBeforeKey: MessagesPage.Key?
// @State private var lastLoadedAfterKey: MessagesPage.Key?
//
//
// guard let minKey = keys.min(), let maxKey = keys.max() else { return }
// guard let conversation else { return }
//
// // update messagesStore about visible range (for sticking)
// debounceTask?.cancel()
// debounceTask = Task {
//     try? await Task.sleep(nanoseconds: 80_000_000)
//     if lastReportedVisibleEdges?.min != minKey || lastReportedVisibleEdges?.max != maxKey {
//         lastReportedVisibleEdges = (min: minKey, max: maxKey)
//         await appStore.send(.conversation(.setVisibleRange(
//             dialog: conversation.participantJid,
//             range: .init(minKey: minKey, maxKey: maxKey)
//         )))
//     }
// }
//
// // load more if needed
// if let index = page.messages.firstIndex(where: { $0.pageKey == minKey }), index < Const.messagesPageOverlap, page.hasBefore {
//     // if page.messages.first?.pageKey == minKey, page.hasBefore {
//     Task {
//         await appStore.send(.conversation(.fetchMessagesPage(
//             conversationId: conversation.id,
//             query: .before(id: minKey, limit: Const.messagesPageSize)
//         )))
//     }
// }
// if let index = page.messages.firstIndex(where: { $0.pageKey == maxKey }), index >= page.messages.count - Const.messagesPageOverlap - 1, page.hasAfter {
//     // if page.messages.last?.pageKey == maxKey, page.hasAfter {
//     Task {
//         await appStore.send(.conversation(.fetchMessagesPage(
//             conversationId: conversation.id,
//             query: .after(id: maxKey, limit: Const.messagesPageSize)
//         )))
//     }
// }
//
