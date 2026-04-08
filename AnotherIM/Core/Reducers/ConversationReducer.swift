import another_tca_swift
import another_xmpp_swift
import Collections
import Foundation

enum ConversationReducer {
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

        case .conversation(.messagesUpdated(_, let messages)):
            newState.conversation.messages = messages

        case .conversationsList(.fetched(let conversations)):
            if let current = state.conversation.current, let conv = conversations.first(where: { $0.id == current.id }) {
                newState.conversation.current = conv
            }

        case .conversation(.clearCurrent):
            newState.conversation = ConversationState()

        case .conversation(.attachmentLoaded(_, let messageId, let wrapper)):
            newState.conversation.attachments[messageId] = wrapper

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
                guard state.conversation.current?.id == dialogId else {
                    return .none
                }

                let newMessagesSet = mergeMessages(
                    existing: state.conversation.messages,
                    incoming: messages
                )

                return .just(.conversation(.messagesFetched(
                    dialogId: dialogId,
                    messages: newMessagesSet,
                    anchorType: anchorType
                )))

            case .messages(.messagesReceivedFromServer(let dialogId, let anchor, let anchorType)):
                guard state.conversation.current?.id == dialogId else {
                    return .none
                }

                return .just(.conversation(.getMessages(
                    dialogId: dialogId,
                    anchor: anchor,
                    anchorType: anchorType
                )))

            case .messages(.messageUpdated(let dialogId, let message)):
                guard state.conversation.current?.id == dialogId else {
                    return .none
                }

                let newMessagesSet = mergeMessages(
                    existing: state.conversation.messages,
                    incoming: [message]
                )

                return .just(.conversation(.messagesUpdated(
                    dialog: dialogId,
                    messages: newMessagesSet
                )))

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
                wrapper: wrapper
            )))

        case .conversation(.loadAttachment(let dialogId, let messageId, let uuid)):
            guard let jid = state.accounts.list.first?.bareJidStr else { return .none }
            let fileManager = await env.fileManager
            guard let userDirectory = try? await fileManager?.directoryForUser(withJid: jid) else { return .none }

            let url = userDirectory.appendingPathComponent(uuid)
            guard let data = try? Data(contentsOf: url) else { return .none }
            guard let container = FileContainer.fromData(data) else { return .none }

            // We currently do not have a guaranteed durable local source of keys at this point.
            // So we preserve the wrapper shape and keep keys nil on disk re-load.
            let wrapper = FileContainerWrapper(container: container, keys: nil)

            return .just(.conversation(.attachmentLoaded(
                dialogId: dialogId,
                messageId: messageId,
                wrapper: wrapper
            )))

        case .conversation(.attachmentLoaded(let dialogId, _, _)):
            return .just(.conversation(.messagesUpdated(dialog: dialogId, messages: state.conversation.messages)))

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
        guard let lhs else {
            return rhs
        }

        // Different anchors/timestamps usually mean different quality snapshots
        // of the same logical message. Prefer the newer anchor.
        if lhs.anchor != rhs.anchor {
            return lhs.anchor < rhs.anchor ? rhs : lhs
        }

        // If timestamps are equal, prefer the richer snapshot.
        // This is critical for attachment / edit / encryption updates where the same
        // message id is re-emitted with the same timestamp but with more resolved data.
        let lhsScore = richnessScore(lhs)
        let rhsScore = richnessScore(rhs)

        if lhsScore != rhsScore {
            return lhsScore < rhsScore ? rhs : lhs
        }

        // If both look equally rich, prefer rhs so that fresh updates are not ignored.
        return rhs
    }

    private static func richnessScore(_ message: Message) -> Int {
        var score = 0

        if message.body != nil {
            score += 1
        }
        if message.oobUrl != nil {
            score += 1
        }
        if message.attachment?.id != nil {
            score += 4
        }
        if message.attachment?.keys != nil {
            score += 4
        }
        if message.attachment != nil {
            score += 6
        }
        if message.encryption != .none {
            score += 1
        }

        return score
    }
}
