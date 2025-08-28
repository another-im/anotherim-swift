import another_xmpp_swift
import SwiftUI

struct ChatsListScreen: View {
    @Environment(\.router) var router

    @State private var conversations: [another_xmpp_swift.Conversation] = []

    var body: some View {
        // Content
        VStack(spacing: 0) {
            // Chats list
            if !conversations.isEmpty {
                List {
                    ForEach(conversations, id: \.self) { conv in
                        ConversationsRow(conversation: conv)
                    }
                }
                .listStyle(.plain)
                .background(Color.Material.Background.light)
            } else {
                Rectangle()
                    .foregroundStyle(.clear)
                Spacer()
            }
        }
        .navigationTitle(L10n.ChatsList.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SharedNavBarButton(
                    image: Image(systemName: "square.and.pencil"),
                    action: {
                        // TODO: Add correct implementation
                        router.showScreen(.push) { _ in
                            ConversationScreen()
                        }
                    }
                )
            }
        }
        .toolbarBackground(Color.Material.Background.dark, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .background(Color.Material.Background.light)
        .task {
            await appStore.send(.conversationsList(.fetch))
            for await state in await appStore.stateStream() {
                conversations = state.conversationsList.list
            }
        }
    }
}

private struct ConversationsRow: View {
    @Environment(\.router) var router

    let conversation: another_xmpp_swift.Conversation

    @State private var isOn: Bool = false

    var body: some View {
        SharedChatRow(
            iconType: .charCircle(conversation.participantJid),
            senderName: conversation.participantName ?? conversation.participantJid,
            lastMessageText: conversation.lastMessageBody,
            lastMessageDateString: conversation.lastMessageDt.chatListDateString()
        )
            .onTapGesture {
                Task {
                    await appStore.send(.conversationsList(.openConversation(id: conversation.id)))
                }
                router.showScreen(.push) { _ in
                    ConversationScreen()
                }
            }
    }
}
