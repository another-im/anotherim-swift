import another_xmpp_swift
import Collections
import Foundation
import SwiftUI

// MARK: - View
struct ConversationScreen: View {
    @Environment(\.router) var router

    @StateObject private var model = ConversationScreenModel()
    @State private var statusText: String = L10n.Chat.Status.LastSeen.recently
    @StateObject private var keyboardObserver = KeyboardObserver()
    @State private var scrollToBottomTrigger: Int = 0
    @State private var listAction: InfiniteViewAction?
    @State private var pendingScrollToBottomAfterSend = false

    @State private var conversation: Conversation?
    @State private var loadingState: ConversationState.LoadingState = .idle
    @State private var currentUserJid: String?
    @State private var messages: OrderedSet<Message> = []
    @State private var maxAttachmentSizeBytes: Int?
    @State private var attachmentError: AttachmentError?

    @State private var rebuildTrigger = 0

    var body: some View {
        Group {
            if shouldShowEmptyState {
                ConversationEmptyScreen()
            } else {
                ConversationList(
                    items: model.listItems,
                    edgeInsets: model.listEdgeInsets,
                    onLoadMore: handleLoadMore,
                    onScrollMetricsChanged: { metrics in
                        guard metrics.contentSize.height > 0 else { return }
                        model.handleInitialMetricsIfNeeded(hasMessages: !model.listItems.isEmpty)
                    },
                    onIsAtBottomChanged: { isAtBottom in
                        model.updateIsAtBottom(isAtBottom)
                    },
                    anchorForItem: { item in
                        item.messageAnchor
                    },
                    action: $listAction,
                    contentBuilder: { item in
                        switch item {
                        case .dateHeader(_, let date):
                            ConversationSectionHeaderView(date: date)

                        case .message(let id, let conversation, let message):
                            if let rowModel = model.rowModelsById[id] {
                                ConversationMessageRow(
                                    message: rowModel.message,
                                    previousMessage: rowModel.previousMessage,
                                    nextMessage: rowModel.nextMessage,
                                    currentUserJid: currentUserJid,
                                    isGroupChat: conversation.type == .group,
                                    senderDisplayName: rowModel.senderDisplayName,
                                    senderAvatarKey: rowModel.senderAvatarKey
                                )
                            }
                        }
                    }
                )
                .onChange(of: model.shouldPerformInitialScroll(hasMessages: !model.listItems.isEmpty)) { _, newValue in
                    guard newValue else { return }

                    listAction = .bottom(animated: false)

                    DispatchQueue.main.async {
                        model.phase = .ready
                    }
                }
                .onChange(of: scrollToBottomTrigger) { _, _ in
                    listAction = .bottom(animated: true)
                }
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
                    showConversationSettings()
                }
            }

            SharedToolbarAvatarView(
                iconType: .charCircle(conversation?.participantJid ?? "")
            ) {
                hideKeyboard()
                showConversationSettings()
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
        .overlay(alignment: .bottom) {
            ConversationBottomFadeOverlay(
                height: model.bottomOverlayHeight + 24
            )
        }
        .overlay(alignment: .bottom) {
            ConversationBottomOverlay(
                loadingState: $loadingState,
                isChatSecure: isChatSecure,
                maxAttachmentSizeBytes: maxAttachmentSizeBytes,
                bottomMargin: model.bottomOverlaySpacing,
                keyboardHeight: model.keyboardHeight,
                bottomSafeAreaInset: model.bottomSafeAreaInset,
                onSendRequested: {
                    pendingScrollToBottomAfterSend = true
                },
                onHeightChange: { newHeight in
                    model.updateInputHeight(newHeight)
                }
            )
        }
        .overlay(alignment: .bottomTrailing) {
            if !model.isAtBottom {
                Button {
                    scrollToBottomTrigger += 1
                } label: {
                    Image(systemName: "arrow.down")
                        .foregroundStyle(Color.Material.Elements.active)
                        .frame(width: 44, height: 44)
                        .materialBackground(cornerRadius: UIConstants.bigCornerRadius)
                }
                .padding(.trailing, UIConstants.defaultPadding)
                .padding(.bottom, model.bottomOverlayHeight + UIConstants.smallPadding)
                .animation(.easeOut(duration: 0.2), value: model.isAtBottom)
                .animation(.easeOut(duration: 0.25), value: model.bottomOverlayHeight)
            }
        }
        .task {
            refreshBottomSafeAreaInset()
            for await state in await appStore.stateStream() {
                currentUserJid = state.accounts.list.first(where: \.isSelected)?.bareJidStr
                conversation = state.conversation.current
                loadingState = state.conversation.loadingState
                messages = state.conversation.messages
                maxAttachmentSizeBytes = state.login.maxAttachmentSizeBytes
                attachmentError = state.conversation.attachmentError
            }
        }
        .onChange(of: messages) { _, _ in rebuildTrigger += 1 }
        .onChange(of: conversation?.id) { _, _ in rebuildTrigger += 1 }
        .onChange(of: currentUserJid) { _, _ in rebuildTrigger += 1 }
        .onChange(of: rebuildTrigger) { _, _ in
            model.rebuildListItems(
                messages: messages,
                conversation: conversation,
                currentUserJid: currentUserJid
            )

            guard pendingScrollToBottomAfterSend else { return }

            pendingScrollToBottomAfterSend = false
            listAction = .bottom(animated: false)
        }
        .onChange(of: attachmentError) { _, newValue in
            guard newValue != nil else {
                model.resetAttachmentErrorAlert()
                return
            }

            guard !model.isAttachmentErrorAlertPresented else { return }
            showAttachmentErrorAlert()
        }
        .onChange(of: keyboardObserver.height) { _, newValue in
            model.updateKeyboardHeight(newValue)
            refreshBottomSafeAreaInset()
        }
        .ignoresSafeArea(.keyboard)
        .ignoresSafeArea(edges: .bottom)
    }
}

// MARK: - Computed Properties
private extension ConversationScreen {
    var isChatSecure: Bool {
        guard let conversation, let currentUserJid else { return true }

        let isChatUnsecured =
            UserData.Chats.List.unsecuredChats[currentUserJid]?.contains(conversation.participantJid) ?? false

        return UserData.General.Security.encryptionEnabled && !isChatUnsecured
    }

    var shouldShowEmptyState: Bool {
        loadingState == .empty
    }

    var firstHistoryAnchor: MessageAnchor? {
        model.listItems.lazy.compactMap(\.messageAnchor).first
    }
}

// MARK: - Actions
private extension ConversationScreen {
    func handleLoadMore(_ edge: Edge) async -> Bool {
        guard edge == .top else { return false }
        guard model.phase == .ready else { return false }
        guard let conversationId = conversation?.id else { return false }
        guard let anchor = firstHistoryAnchor else { return false }

        await appStore.send(.conversation(.getMessages(
            dialogId: conversationId,
            anchor: anchor,
            anchorType: .backward
        )))

        return true
    }

    func showConversationSettings() {
        router.showScreen(.push) { _ in
            if let conversation, conversation.type == .group, let currentUserJid {
                GroupSettingsScreen(currentUserJid: currentUserJid, roomJid: conversation.id)
            } else {
                ConversationSettingsScreen()
            }
        }
    }

    func showAttachmentErrorAlert() {
        model.isAttachmentErrorAlertPresented = true
        router.showAlert(
            .alert,
            title: L10n.Conversation.Attachment.errorTitle,
            subtitle: L10n.Conversation.Attachment.errorMessage,
            alert: {
                Button(
                    role: .cancel,
                    action: {
                        model.isAttachmentErrorAlertPresented = false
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

    func hideKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
    }
}

// MARK: - Helpers
private extension ConversationScreen {
    func refreshBottomSafeAreaInset() {
        guard
            let windowScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first,
            let window = windowScene.windows.first(where: \.isKeyWindow)
        else {
            return
        }

        model.updateBottomSafeAreaInset(window.safeAreaInsets.bottom)
    }
}

// MARK: - Overlays
private struct ConversationBottomOverlay: View {
    @Binding var loadingState: ConversationState.LoadingState

    let isChatSecure: Bool
    let maxAttachmentSizeBytes: Int?
    let bottomMargin: CGFloat
    let keyboardHeight: CGFloat
    let bottomSafeAreaInset: CGFloat
    let onSendRequested: () -> Void
    let onHeightChange: (CGFloat) -> Void

    var body: some View {
        ConversationTextInput(
            loadingState: $loadingState,
            isChatSecure: isChatSecure,
            maxAttachmentSizeBytes: maxAttachmentSizeBytes,
            onSendRequested: onSendRequested
        ) { newHeight in
            onHeightChange(newHeight)
        }
        .padding(.horizontal, UIConstants.smallPadding)
        .padding(.bottom, bottomSafeAreaInset + bottomMargin + keyboardHeight)
        .animation(.easeOut(duration: 0.25), value: keyboardHeight)
    }
}

private struct ConversationBottomFadeOverlay: View {
    let height: CGFloat

    var body: some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(color: .black.opacity(0.08), location: 0.45),
                .init(color: .black.opacity(0.16), location: 0.72),
                .init(color: .black.opacity(0.24), location: 1)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: height)
        .allowsHitTesting(false)
        .ignoresSafeArea(edges: .bottom)
    }
}
