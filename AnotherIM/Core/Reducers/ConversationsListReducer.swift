import another_tca_swift
import another_xmpp_swift
import Foundation

enum ConversationsListReducer {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .conversationsList(.fetched(let conversations)):
            newState.conversationsList.list = conversations

        case .conversationsList(.conversationCreated(let conversation)):
            newState.conversationsList.list.append(conversation)

        case .muc(.roomDestroyed(let roomJid, _, _)):
            newState.conversationsList.list.removeAll { $0.participantJid == roomJid }

        case .muc(.roomLeft(let roomJid, _, _)):
            newState.conversationsList.list.removeAll { $0.participantJid == roomJid }

        case .conversationsList(.ensureGroupConversation(let roomJid)):
            if !newState.conversationsList.list.contains(where: { $0.participantJid == roomJid }) {
                newState.conversationsList.list.append(makeGroupConversation(roomJid: roomJid))
            }

        default:
            break
        }
        return newState
    }

    static func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .conversationsList(.fetch):
            // TODO: for now it works wrong, use account selector in future
            let actions: [AppAction] = await env.clients.map {
                .clients(.clientSend(bareJid: $0.key, action: .conversations(.fetchAll)))
            }
            return .seq(actions)

        case .clients(let .clientEventReceived(_, event)):
            switch event {
            case .conversations(.fetched(let conversations)):
                return .just(.conversationsList(.fetched(conversations)))

            default:
                return .none
            }

        // TODO: fix selecting proper account
        case .conversationsList(.openConversation(let dialogId)):
            return .just(.conversation(.open(
                dialogId: dialogId,
                ownerBareJid: state.accounts.list.first?.bareJidStr ?? "",
                pageSize: Const.mamRequestPageSize
            )))

        case .conversationsList(.makeAndOpenConversation(with: let jid)):
            if state.conversationsList.list.contains(where: { $0.participantJid == jid }) {
                // conversation already exists
                return .just(.conversationsList(.openConversation(id: jid)))
            } else {
                let conversation = another_xmpp_swift.Conversation(
                    participantJid: jid,
                    participantName: nil,
                    lastMessageId: "",
                    lastMessageDt: Date(),
                    lastMessageBody: "",
                    type: .chat
                )
                return .just(.conversationsList(.conversationCreated(conversation)))
            }

        case .conversationsList(.makeAndOpenGroupConversation(let roomJid)):
            if state.conversationsList.list.contains(where: { $0.participantJid == roomJid }) {
                // conversation already exists
                return .just(.conversationsList(.openConversation(id: roomJid)))
            } else {
                let conversation = makeGroupConversation(roomJid: roomJid)
                return .just(.conversationsList(.conversationCreated(conversation)))
            }

        case .conversationsList(.conversationCreated(let conversation)):
            return .just(.conversationsList(.openConversation(id: conversation.id)))

        default:
            return .none
        }
    }

    private static func makeGroupConversation(roomJid: String) -> another_xmpp_swift.Conversation {
        another_xmpp_swift.Conversation(
            participantJid: roomJid,
            participantName: nil,
            lastMessageId: "",
            lastMessageDt: Date(),
            lastMessageBody: "",
            type: .group
        )
    }
}
