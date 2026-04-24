import another_tca_swift
import another_xmpp_swift
import Foundation

enum ConversationReducer {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var state = state

        switch action {
        case .conversation(.open(let dialogId, let ownerBareJid)):
            state.conversationState.windowGeneration &+= 1
            state.conversationState.dialogId = dialogId
            state.conversationState.ownerBareJid = ownerBareJid
            state.conversationState.messages = []
            state.conversationState.isInitialLoading = true
            state.conversationState.isLoadingOlder = false

        case .conversation(.close):
            let generation = state.conversationState.windowGeneration &+ 1
            state.conversationState = .init(windowGeneration: generation)

        case .conversation(.commitWindow(let commit)):
            guard state.conversationState.windowGeneration == commit.windowGeneration else { break }
            state.conversationState.messages = commit.messages
            state.conversationState.isInitialLoading = commit.isInitialLoading
            state.conversationState.isLoadingOlder = commit.isLoadingOlder

        case .conversation(.participantStateUpdated(let pState)):
            state.conversationState.participantState = pState

        default:
            break
        }

        return state
    }

    static func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .conversation(let action):
            return await processConversation(state: state, action: action, env: env)

        case .clients(.clientEventReceived(let bareJid, let event)):
            switch event {
            case .messages(let messagesEvent):
                return await processMessagesEvent(state: state, bareJid: bareJid, event: messagesEvent, env: env)

            case .conversations(.chatStateUpdated(let chatState)):
                return .just(.conversation(.participantStateUpdated(chatState)))

            default:
                return .none
            }

        default:
            return .none
        }
    }
}

private extension ConversationReducer {
    static func processConversation(state: AppState, action: AppAction.ConversationAction, env _: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .open:
            guard
                let dialogId = state.conversationState.dialogId,
                let ownerBareJid = state.conversationState.ownerBareJid
            else { return .none }

            return .just(.clients(.clientSend(bareJid: ownerBareJid, action: .messages(.getMessages(
                dialogId: dialogId,
                anchor: nil,
                type: .backward,
                limit: Const.msgHistoryPageSize
            )))))

        case .close, .commitWindow:
            return .none

        case .loadInitial:
            guard
                let dialogId = state.conversationState.dialogId,
                let ownerBareJid = state.conversationState.ownerBareJid,
                !state.conversationState.isInitialLoading
            else { return .none }

            return .seq([
                .conversation(.commitWindow(.init(
                    windowGeneration: state.conversationState.windowGeneration,
                    messages: state.conversationState.messages,
                    isInitialLoading: true,
                    isLoadingOlder: false
                ))),
                .clients(.clientSend(bareJid: ownerBareJid, action: .messages(.getMessages(
                    dialogId: dialogId,
                    anchor: nil,
                    type: .backward,
                    limit: Const.msgHistoryPageSize
                ))))
            ])

        case .loadOlder:
            guard
                let dialogId = state.conversationState.dialogId,
                let ownerBareJid = state.conversationState.ownerBareJid,
                !state.conversationState.isInitialLoading,
                !state.conversationState.isLoadingOlder
            else { return .none }

            guard let anchor = state.conversationState.messages.first?.anchor else {
                return .just(.conversation(.loadInitial))
            }

            return .seq([
                .conversation(.commitWindow(.init(
                    windowGeneration: state.conversationState.windowGeneration,
                    messages: state.conversationState.messages,
                    isInitialLoading: false,
                    isLoadingOlder: true
                ))),
                .clients(.clientSend(bareJid: ownerBareJid, action: .messages(.getMessages(
                    dialogId: dialogId,
                    anchor: anchor,
                    type: .backward,
                    limit: Const.msgHistoryPageSize
                ))))
            ])

        case .sendText(let text):
            guard
                let dialogId = state.conversationState.dialogId,
                let ownerBareJid = state.conversationState.ownerBareJid
            else { return .none }
            return .just(.clients(.clientSend(bareJid: ownerBareJid, action: .messages(.sendMessage(dialogId: dialogId, text: text)))))

        default:
            return .none
        }
    }

    static func processMessagesEvent(state: AppState, bareJid: String, event: another_xmpp_swift.ClientEvent.Messages, env _: AppEnvironment) async -> AsyncStream<AppAction> {
        guard state.conversationState.ownerBareJid == bareJid else { return .none }
        switch event {
        case .messagesFetchedFromDb(let dialogId, let messages, let anchorType):
            guard state.conversationState.dialogId == dialogId else { return .none }
            return .just(.conversation(.commitWindow(buildCommit(
                state: state.conversationState,
                existsMessages: state.conversationState.messages,
                fetchedMessages: messages,
                anchorType: anchorType
            ))))

        case .messagesReceivedFromServer(let dialogId, let anchor, let anchorType):
            guard state.conversationState.dialogId == dialogId else { return .none }

            return .just(.clients(.clientSend(bareJid: bareJid, action: .messages(.getMessages(
                dialogId: dialogId,
                anchor: anchor,
                type: anchorType,
                limit: Const.msgHistoryPageSize
            )))))

        case .messageUpdated(let dialogId, let message):
            guard state.conversationState.dialogId == dialogId else { return .none }
            guard state.conversationState.messages.contains(where: { $0.anchor == message.anchor }) else { return .none }
            let messages = ConversationReducer.merge(
                currentMessages: state.conversationState.messages,
                incomingMessages: [message],
                byMessageUpdate: true
            )

            return .just(.conversation(.commitWindow(.init(
                windowGeneration: state.conversationState.windowGeneration,
                messages: messages,
                isInitialLoading: state.conversationState.isInitialLoading,
                isLoadingOlder: state.conversationState.isLoadingOlder
            ))))
        }
    }

    static func buildCommit(state: ConversationState, existsMessages: [Message], fetchedMessages: [Message], anchorType: MessageAnchorType) -> ConversationState.ConversationPageCommit {
        let messages = ConversationReducer.merge(
            currentMessages: existsMessages,
            incomingMessages: fetchedMessages,
            byMessageUpdate: false
        )
        return .init(
            windowGeneration: state.windowGeneration,
            messages: messages,
            isInitialLoading: false,
            isLoadingOlder: state.isLoadingOlder && anchorType != .backward
        )
    }

    static func merge(currentMessages: [Message], incomingMessages: [Message], byMessageUpdate: Bool) -> [Message] {
        guard !currentMessages.isEmpty else {
            return incomingMessages.sorted { $0.anchor < $1.anchor }
        }

        guard !incomingMessages.isEmpty else { return currentMessages }

        func choosePreferredMessage(currentMessage: Message?, incomingMessage: Message) -> Message {
            guard let currentMessage else { return incomingMessage }
            let currentScore = richnessScore(currentMessage)
            let incomingScore = richnessScore(incomingMessage)
            if currentScore != incomingScore {
                return currentScore < incomingScore ? incomingMessage : currentMessage
            }
            return byMessageUpdate ? incomingMessage : currentMessage
        }

        var mergedByAnchor: [MessageAnchor: Message] = [:]
        mergedByAnchor.reserveCapacity(currentMessages.count + incomingMessages.count)

        for currentMessage in currentMessages {
            mergedByAnchor[currentMessage.anchor] = currentMessage
        }

        for incomingMessage in incomingMessages {
            mergedByAnchor[incomingMessage.anchor] = choosePreferredMessage(
                currentMessage: mergedByAnchor[incomingMessage.anchor],
                incomingMessage: incomingMessage
            )
        }

        return mergedByAnchor.values.sorted { $0.anchor < $1.anchor }
    }

    static func richnessScore(_ message: Message) -> Int {
        (message.body == nil ? 0 : 1)
            + (message.oobUrl == nil ? 0 : 1)
            + (message.attachment?.id == nil ? 0 : 4)
            + (message.attachment?.keys == nil ? 0 : 4)
            + (message.attachment == nil ? 0 : 6)
            + (message.encryption == .none ? 0 : 1)
    }
}
