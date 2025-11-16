import another_tca_swift
import another_xmpp_swift
import Foundation

enum ConversationReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .conversationsList(.openConversation(let id)):
            newState.conversation.current = state.conversationsList.list.first { $0.id == id }

        case .conversation(.getMessages(_, let anchor, _)):
            newState.conversation.loadingState = anchor == nil ? .loadingInitial : .loadingHistory

        case .conversation(.messagesFetched(_, let newMessages, let anchorType)):
            switch anchorType {
            case .backward:
                newState.conversation.messages.insert(contentsOf: newMessages, at: 0)

            case .forward:
                newState.conversation.messages.append(contentsOf: newMessages)
            }

            newState.conversation.loadingState = newState.conversation.messages.isEmpty ? .empty : .loaded

        case .conversation(.sendText), .conversation(.sendAttachment):
            newState.conversation.loadingState = .sending

        case .conversation(.messageUpdated(_, let messages)):
            newState.conversation.messages = messages

        case .conversationsList(.fetched(let conversations)):
            if let current = state.conversation.current, let conv = conversations.first(where: { $0.id == current.id }) {
                newState.conversation.current = conv
            }

        case .conversation(.clearCurrent):
            newState.conversation = ConversationState()

        case .conversation(.attachmentLoaded(_, let messageId, let container)):
            newState.conversation.attachments[messageId] = container

        default:
            break
        }
        return newState
    }

    static func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .clients(.clientAttached(let bareJid)):
            return .just(.clients(.clientSend(bareJid: bareJid, action: .conversations(.fetchAll))))

        case .conversationsList(.openConversation(let id)):
            return .just(.conversation(.getMessages(dialogId: id, anchor: nil, anchorType: .backward)))

        case .conversation(.getMessages(let dialogId, let anchor, let anchorType)):
            // TODO: fix this with account selection
            return .just(.clients(.clientSend(bareJid: state.accounts.list.first?.bareJidStr ?? "", action: .messages(.getMessages(dialogId: dialogId, anchor: anchor, type: anchorType, limit: Const.messagesLimitSize)))))

        case .clients(.clientEventReceived(_, let event)):
            switch event {
            case .messages(.messagesFetchedFromDb(let dialogId, let messages, let anchorType)):
                return .just(.conversation(.messagesFetched(dialogId: dialogId, messages: messages.reversed(), anchorType: anchorType)))

            case .messages(.messagesReceivedFromServer(let dialogId, let anchor, let anchorType)):
                return .just(.conversation(.getMessages(dialogId: dialogId, anchor: anchor, anchorType: anchorType)))

            case .messages(.messageUpdated(let dialogId, let message)):
                var allMessages = state.conversation.messages
                guard let index = allMessages.firstIndex(where: { $0.id == message.id }) else { return .none }
                allMessages[index] = message
                return .just(.conversation(.messageUpdated(dialog: dialogId, messages: allMessages)))

            default:
                return .none
            }

        case .conversation(.sendText(let text)):
            guard let conversation = state.conversation.current else { return .none }
            return .just(
                .clients(
                    .clientSend(
                        bareJid: state.accounts.list.first?.bareJidStr ?? "",
                        action: .messages(.sendMessage(dialogId: conversation.id, text: text))
                    )
                )
            )

        case .conversation(.attachmentDownloaded(let dialogId, let messageId, let wrapper)):
            return .just(.conversation(.attachmentLoaded(
                dialogId: dialogId,
                messageId: messageId,
                container: wrapper.container
            )))

        case .conversation(.loadAttachment(let dialogId, let messageId, let uuid)):
            // TODO: fix this with account selection
            guard let jid = state.accounts.list.first?.bareJidStr else { return .none }
            let fileManager = await env.fileManager
            guard let userDirectory = try? await fileManager?.directoryForUser(withJid: jid) else { return .none }
            let url = userDirectory.appendingPathComponent(uuid)
            guard let data = try? Data(contentsOf: url) else { return .none }
            guard let container = FileContainer.fromData(data) else { return .none }
            return .just(.conversation(.attachmentLoaded(dialogId: dialogId, messageId: messageId, container: container)))

        default:
            return .none
        }
    }
}
