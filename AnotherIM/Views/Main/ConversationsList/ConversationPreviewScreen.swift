import another_xmpp_swift
import Combine
import Foundation
import SwiftUI

struct ConversationPreviewScreen: View {
    @Environment(\.router) var router

    @State private var conversation: Conversation?
    @State private var messages: [Message] = []

    var body: some View {
        // Content
        VStack(spacing: 0) {
            ZStack {
                VStack(spacing: 2) {
                    Text(conversation?.participantName ?? conversation?.participantJid ?? L10n.Conversation.title)
                        .font(.title2semibold)
                        .foregroundStyle(Color.Material.Text.main)
                        .lineLimit(1)

                    Text(L10n.Chat.Status.LastSeen.recently)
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
                if !messages.isEmpty {
                    ConversationCollectionContainer(
                        statusItemState: .constant(.hidden),
                        messages: messages
                    ) { message in
                        ConversationMessageRow(
                            message: message,
                            isSelectMode: .constant(false),
                            isSelected: .constant(false)
                        )
                    }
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
                messages = state.conversation.messages
            }
        }
        .onDisappear {
            Task {
                await appStore.send(.conversation(.clearCurrent))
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
