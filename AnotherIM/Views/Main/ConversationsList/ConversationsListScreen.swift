import another_xmpp_swift
import SwiftUI

struct ChatsListScreen: View {
    @Environment(\.router) var router
    @Environment(\.isTabBarHidden) var isTabBarHidden
    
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
                Button(
                    action: {
                        print("\nButton action not implemented\n")
                        // TODO: remove navigation, it was used for test
                        router.showScreen(.push) { _ in
                            ConversationScreen()
                        }
                    }, label: {
                        Image(systemName: "square.and.pencil")
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .font(.head2semibold)
                            .frame(width: 20, height: 20)
                            .foregroundStyle(Color.Material.Elements.active)
                            .padding(12)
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

    var body: some View {
        SharedListRow(iconType: .charCircle(conversation.participantJid), text: conversation.lastMessageBody, controlType: .none)
            .onTapGesture {
                Task {
                    await appStore.send(.conversationsList(.openConversation(id: conversation.id)))
                }
                router.showScreen(.push) { _ in
                    ConversationScreen()
                        .navigationBarBackButtonHidden()
                }
            }
    }
}
