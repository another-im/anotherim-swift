import another_xmpp_swift
import Combine
import Foundation
import SwiftUI

struct ConversationScreen: View {
    @Environment(\.router) var router

    @State private var conversation: Conversation?
    @State private var loadingState: ConversationState.LoadingState = .idle

    @State private var currentUserJid: String?
    @State private var statusText: String = L10n.Chat.Status.LastSeen.recently

    @State private var inputHeight: CGFloat = 0
    @State private var needScrollToBottom: (() -> Void)?

    private var isChatSecure: Bool {
        guard let conversation, let currentUserJid else { return true }
        let isChatUnsecured = UserData.Chats.List.unsecuredChats[currentUserJid]?.contains(conversation.participantJid) ?? false

        return UserData.General.Security.encryptionEnabled && !isChatUnsecured
    }

    var body: some View {
        // Content
        VStack(spacing: 0) {
            // Msg list
            Group {
                switch loadingState {
                case .idle:
                    EmptyView()

                case .empty:
                    ConversationEmptyScreen()

                case .loadingInitial:
                    ConversationLoadingScreen()

                default:
                    ConversationCollectionContainer(
                        inputHeight: $inputHeight,
                        needScrollToBottom: $needScrollToBottom
                    )
                }
            }
            .ignoresSafeArea()
        }
        .background(
            Color.Material.Background.light
                .ignoresSafeArea()
        )
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                SharedNavBarButton(
                    image: Image(systemName: "chevron.left")
                ) {
                    router.dismissScreen()
                    Task {
                        await appStore.send(.conversation(.clearCurrent))
                    }
                }
            }

            ToolbarItem(placement: .principal) {
                VStack(spacing: 2) {
                    Text(conversation?.participantName ?? conversation?.participantJid ?? L10n.Conversation.title)
                        .font(.title2semibold)
                        .foregroundStyle(Color.Material.Text.main)
                        .lineLimit(1)

                    Text(statusText)
                        .font(.body3)
                        .foregroundStyle(Color.Material.Text.sub)
                }
                .onTapGesture {
                    router.showScreen(.push) { _ in
                        ConversationSettingsScreen()
                    }
                }
            }

            ToolbarItem(placement: .topBarTrailing) {
                SharedAvatarView(
                    iconType: .charCircle(conversation?.participantJid ?? ""),
                    iconSize: .small
                )
                .onTapGesture {
                    router.showScreen(.push) { _ in
                        ConversationSettingsScreen()
                    }
                }
            }
        }
        .safeAreaInset(edge: .top) {
            if !isChatSecure {
                ConversationEncryptionWarningView()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ConversationTextInput(
                isChatSecure: isChatSecure,
                needScrollToBottom: $needScrollToBottom
            ) { newHeight in
                inputHeight = newHeight
            }
        }
        .task {
            for await state in await appStore.stateStream() {
                currentUserJid = state.accounts.list.filter { $0.isSelected }.first?.bareJidStr
                conversation = state.conversation.current
                loadingState = state.conversation.loadingState
            }
        }
    }
}
