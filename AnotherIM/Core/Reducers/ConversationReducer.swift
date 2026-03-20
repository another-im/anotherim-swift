import another_tca_swift
import another_xmpp_swift
import Collections
import Foundation

enum ConversationReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .conversationsList(.openConversation(let id)):
            newState.conversation.current = state.conversationsList.list.first { $0.id == id }

        case .conversation(.getMessages(_, let anchor, _)):
            newState.conversation.loadingState = anchor == nil ? .loadingInitial : .loadingHistory

        case .conversation(.messagesFetched(_, let messages, _)):
            newState.conversation.messages = messages
            newState.conversation.loadingState = newState.conversation.messages.isEmpty ? .empty : .loaded

        case .conversation(.sendText), .conversation(.sendAttachment):
            newState.conversation.loadingState = .sending

        case .conversation(.replyToMessage(let message)):
            newState.conversation.replyToMessage = message

        case .conversation(.clearReplyTarget):
            newState.conversation.replyToMessage = nil

        case .conversation(.deleteMessage(_, let messageId)):
            // TODO: - Don't affect history, only UI
            if let message = newState.conversation.messages.firstIndex(where: { $0.id == messageId }) {
                newState.conversation.messages.remove(at: message)
            }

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
                let newMessagesSet = mergeMessages(existing: state.conversation.messages, incoming: messages)
                return .just(.conversation(.messagesFetched(dialogId: dialogId, messages: newMessagesSet, anchorType: anchorType)))

            case .messages(.messagesReceivedFromServer(let dialogId, let anchor, let anchorType)):
                return .just(.conversation(.getMessages(dialogId: dialogId, anchor: anchor, anchorType: anchorType)))

            case .messages(.messageUpdated(let dialogId, let message)):
                let newMessagesSet = mergeMessages(existing: state.conversation.messages, incoming: [message])
                return .just(.conversation(.messageUpdated(dialog: dialogId, messages: newMessagesSet)))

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

    private static func mergeMessages(existing: OrderedSet<Message>, incoming: [Message]) -> OrderedSet<Message> {
        var messageByIdDict: [String: Message] = [:]
        messageByIdDict.reserveCapacity(existing.count + incoming.count)

        for message in existing {
            messageByIdDict[message.id] = choosePreferred(messageByIdDict[message.id], message)
        }
        for message in incoming {
            messageByIdDict[message.id] = choosePreferred(messageByIdDict[message.id], message)
        }

        let merged = messageByIdDict.values.sorted { $0.anchor < $1.anchor }
        return OrderedSet(merged)
    }

    private static func choosePreferred(_ lhs: Message?, _ rhs: Message) -> Message {
        guard let lhs else { return rhs }

        let lhsIsServerBacked = lhs.archiveId != nil || lhs.serverTs != nil
        let rhsIsServerBacked = rhs.archiveId != nil || rhs.serverTs != nil
        if lhsIsServerBacked != rhsIsServerBacked {
            return rhsIsServerBacked ? rhs : lhs
        }

        if lhs.ts != rhs.ts {
            return lhs.ts < rhs.ts ? rhs : lhs
        }
        if lhs.clientTs != rhs.clientTs {
            return lhs.clientTs < rhs.clientTs ? rhs : lhs
        }

        return lhs.rawXml.count <= rhs.rawXml.count ? rhs : lhs
    }
}
