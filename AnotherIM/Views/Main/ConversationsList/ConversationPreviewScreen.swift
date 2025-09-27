import another_xmpp_swift
import Combine
import Foundation
import SwiftUI

struct ConversationPreviewScreen: View {
    @Environment(\.router) var router

    @State var conversation: Conversation?
    @State private var page: another_xmpp_swift.MessagesPage.Page = .blank

    var body: some View {
        // Content
        VStack(spacing: 0) {
            ZStack {
                VStack(spacing: 2) {
                    Text(conversation?.participantName ?? conversation?.participantJid ?? L10n.Conversation.title)
                        .font(.title2semibold)
                        .foregroundStyle(Color.Material.Text.main)
                        .lineLimit(1)

                    Text(L10n.Conversation.LastSeen.recently)
                        .font(.body3)
                        .foregroundStyle(Color.Material.Text.sub)
                }

                HStack {
                    Spacer()

                    SharedAvatarView(
                        iconType: .charCircle(conversation?.participantJid ?? ""),
                        iconSize: .small
                    )
                }
            }
            .padding(.horizontal, UIConstants.defaultPadding)
            .frame(height: 44)
            .background(Material.ultraThin)

            Divider()

            // Msg list
            Group {
                let messages = page.messages.reversed()
                if !messages.isEmpty {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(messages) { message in
                                ConversationMessageRow(message: message)
                                    .id(message.id)
                                    .flip()
                            }
                        }
                    }
                    .flip()
                } else {
                    emptyChatView
                }
            }
        }
        .background(
            Color.Material.Background.light
                .ignoresSafeArea()
        )
        .task {
            for await state in await appStore.stateStream() {
                conversation = state.conversation.current
                if page != state.conversation.messagesPage {
                    page = state.conversation.messagesPage
                }
            }
        }
    }

    private var emptyChatView: some View {
        ContentUnavailableView {
            Label(L10n.Conversation.Empty.title, systemImage: "eyes")
        } description: {
            Text(L10n.Conversation.Empty.subtitle)
        }
    }
}
