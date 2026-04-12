import another_tca_swift
import another_xmpp_swift
import Foundation

enum ConversationReducer {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var state = state

        switch action {
        case .conversation(.open(let dialogId, let ownerBareJid, let pageSize)):
            state.conversationState.windowGeneration &+= 1
            state.conversationState.dialogId = dialogId
            state.conversationState.ownerBareJid = ownerBareJid
            state.conversationState.pageSize = max(1, pageSize)
            state.conversationState.messages = []
            state.conversationState.isInitialLoading = true
            state.conversationState.isLoadingOlder = false

        case .conversation(.close):
            let generation = state.conversationState.windowGeneration &+ 1
            let pageSize = max(1, state.conversationState.pageSize)
            state.conversationState = .init(windowGeneration: generation, pageSize: pageSize)

        case .conversation(.commitWindow(let commit)):
            guard state.conversationState.windowGeneration == commit.windowGeneration else { break }
            state.conversationState.messages = commit.messages
            state.conversationState.isInitialLoading = commit.isInitialLoading
            state.conversationState.isLoadingOlder = commit.isLoadingOlder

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
            guard case .messages(let messagesEvent) = event else { return .none }
            return await processMessagesEvent(state: state, bareJid: bareJid, event: messagesEvent, env: env)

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
                limit: max(1, state.conversationState.pageSize)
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
                    limit: max(1, state.conversationState.pageSize)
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
                    limit: max(1, state.conversationState.pageSize)
                ))))
            ])

        case .sendText(let text):
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard
                !text.isEmpty,
                let dialogId = state.conversationState.dialogId,
                let ownerBareJid = state.conversationState.ownerBareJid
            else { return .none }
            return .just(.clients(.clientSend(bareJid: ownerBareJid, action: .messages(.sendMessage(dialogId: dialogId, text: text)))))
        }
    }

    static func processMessagesEvent(state: AppState, bareJid: String, event: another_xmpp_swift.ClientEvent.Messages, env _: AppEnvironment) async -> AsyncStream<AppAction> {
        guard state.conversationState.ownerBareJid == bareJid else { return .none }
        switch event {
        case .messagesFetchedFromDb(let dialogId, let messages, let anchorType):
            guard state.conversationState.dialogId == dialogId else { return .none }
            return .just(.conversation(.commitWindow(buildCommit(
                state: state.conversationState,
                fetchedMessages: messages,
                anchorType: anchorType
            ))))

        case .messagesReceivedFromServer(let dialogId, let anchor, let anchorType):
            guard state.conversationState.dialogId == dialogId else { return .none }

            return .just(.clients(.clientSend(bareJid: bareJid, action: .messages(.getMessages(
                dialogId: dialogId,
                anchor: anchor,
                type: anchorType,
                limit: max(1, state.conversationState.pageSize)
            )))))

        case .messageUpdated(let dialogId, let message):
            guard state.conversationState.dialogId == dialogId else { return .none }
            guard let messages = update(state.conversationState.messages, with: message) else { return .none }

            return .just(.conversation(.commitWindow(.init(
                windowGeneration: state.conversationState.windowGeneration,
                messages: messages,
                isInitialLoading: state.conversationState.isInitialLoading,
                isLoadingOlder: state.conversationState.isLoadingOlder
            ))))
        }
    }

    static func buildCommit(state: ConversationState, fetchedMessages: [Message], anchorType: MessageAnchorType) -> ConversationState.ConversationPageCommit {
        let batch = deduplicate(fetchedMessages)
        let messages = state.isInitialLoading && anchorType == .backward ? batch : merge(state.messages, batch)
        return .init(
            windowGeneration: state.windowGeneration,
            messages: messages,
            isInitialLoading: false,
            isLoadingOlder: state.isLoadingOlder && anchorType != .backward
        )
    }

    static func merge(_ current: [Message], _ incoming: [Message]) -> [Message] {
        deduplicate(current + incoming)
    }

    static func update(_ current: [Message], with updated: Message) -> [Message]? {
        guard current.contains(where: { $0.anchor == updated.anchor }) else { return nil }
        return deduplicate(current + [updated])
    }

    static func deduplicate(_ messages: [Message]) -> [Message] {
        var result: [MessageAnchor: Message] = [:]
        for message in messages {
            result[message.anchor] = choosePreferred(result[message.anchor], message)
        }
        return result.values.sorted { $0.anchor < $1.anchor }
    }

    static func choosePreferred(_ lhs: Message?, _ rhs: Message) -> Message {
        guard let lhs else { return rhs }
        let lhsScore = richnessScore(lhs)
        let rhsScore = richnessScore(rhs)
        if lhsScore != rhsScore { return lhsScore < rhsScore ? rhs : lhs }
        return rhs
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
