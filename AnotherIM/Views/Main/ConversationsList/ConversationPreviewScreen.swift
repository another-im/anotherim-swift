import another_xmpp_swift
import Combine
import Foundation
import SwiftUI

struct ConversationPreviewScreen: View {
    @Environment(\.router) var router

    @State private var conversation: Conversation?
    @State private var loadingState: ConversationState.LoadingState = .idle

    @State private var didInitialRender = false

    var body: some View {
        // Content
        VStack(spacing: 0) {
            Group {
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
                .padding(.vertical, UIConstants.mediumPadding)
                .background(Material.ultraThin)

                Divider()
            }
            .zIndex(100)

            // Msg list
            Group {
                switch loadingState {
                case .idle:
                    EmptyView()

                case .empty:
                    ConversationEmptyScreen()
                        .onAppear {
                            didInitialRender.toggle()
                        }

                default:
                    ConversationCollectionContainer(
                        didInitialRender: $didInitialRender,
                        inputHeight: .constant(.zero),
                        needScrollToBottom: .constant(nil)
                    )
                    .conversationOnLoading(didInitialRender)
                }
            }
            .ignoresSafeArea()
        }
        .gradientBackground()
        .task {
            for await state in await appStore.stateStream() {
                conversation = state.conversation.current
                loadingState = state.conversation.loadingState
            }
        }
        .onDisappear {
            Task {
                await appStore.send(.conversation(.clearCurrent))
            }
        }
    }
}
