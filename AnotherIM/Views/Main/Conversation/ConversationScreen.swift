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
    @State private var didInitialRender = false

    @State private var maxAttachmentSizeBytes: Int?
    @State private var attachmentError: AttachmentError?
    @State private var isAttachmentErrorAlertPresented = false

    private var isChatSecure: Bool {
        guard let conversation, let currentUserJid else { return true }
        let isChatUnsecured = UserData.Chats.List.unsecuredChats[currentUserJid]?.contains(conversation.participantJid) ?? false

        return UserData.General.Security.encryptionEnabled && !isChatUnsecured
    }

    var body: some View {
        // Content
        ConversationCollectionContainer(
            didInitialRender: $didInitialRender,
            inputHeight: $inputHeight,
            needScrollToBottom: $needScrollToBottom
        )
        .conversationOnLoading(didInitialRender)
        .ignoresSafeArea()
        .overlay {
            switch loadingState {
            case .empty:
                ConversationEmptyScreen()
                    .onAppear {
                        didInitialRender.toggle()
                    }

            default:
                EmptyView()
            }
        }
        .gradientBackground()
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            SharedNavBarButton(
                placement: .navigation,
                image: Image(systemName: "chevron.left")
            ) {
                router.dismissScreen()
                Task {
                    await appStore.send(.conversation(.clearCurrent))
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
                        if
                            let conversation, conversation.type == .group,
                            let currentUserJid
                        {
                            GroupSettingsScreen(currentUserJid: currentUserJid, roomJid: conversation.id)
                        } else {
                            ConversationSettingsScreen()
                        }
                    }
                }
            }

            SharedToolbarAvatarView(
                iconType: .charCircle(conversation?.participantJid ?? "")
            ) {
                hideKeyboard()
                router.showScreen(.push) { _ in
                    if
                        let conversation, conversation.type == .group,
                        let currentUserJid
                    {
                        GroupSettingsScreen(currentUserJid: currentUserJid, roomJid: conversation.id)
                    } else {
                        ConversationSettingsScreen()
                    }
                }
            }
        }
        .simultaneousGesture(
            TapGesture().onEnded {
                hideKeyboard()
            }
        )
        .safeAreaInset(edge: .top) {
            if !isChatSecure {
                ConversationEncryptionWarningView()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: UIConstants.defaultSpacing) {
            ConversationTextInput(
                loadingState: $loadingState,
                needScrollToBottom: $needScrollToBottom,
                isChatSecure: isChatSecure,
                maxAttachmentSizeBytes: maxAttachmentSizeBytes
            ) { newHeight in
                inputHeight = newHeight
            }
        }
        .task {
            for await state in await appStore.stateStream() {
                currentUserJid = state.accounts.list.filter { $0.isSelected }.first?.bareJidStr
                conversation = state.conversation.current
                loadingState = state.conversation.loadingState
                maxAttachmentSizeBytes = state.login.maxAttachmentSizeBytes
                attachmentError = state.conversation.attachmentError
            }
        }
        .onChange(of: attachmentError) { _, newValue in
            guard newValue != nil else {
                isAttachmentErrorAlertPresented = false
                return
            }
            guard !isAttachmentErrorAlertPresented else { return }
            showAttachmentErrorAlert()
        }
    }

    private func showAttachmentErrorAlert() {
        isAttachmentErrorAlertPresented = true
        router.showAlert(
            .alert,
            title: L10n.Conversation.Attachment.errorTitle,
            subtitle: L10n.Conversation.Attachment.errorMessage,
            alert: {
                Button(
                    role: .cancel,
                    action: {
                        isAttachmentErrorAlertPresented = false
                        Task {
                            await appStore.send(.conversation(.clearAttachmentError))
                        }
                    },
                    label: {
                        Text(L10n.Global.cancel)
                    }
                )
            }
        )
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
    }
}
