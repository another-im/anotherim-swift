import another_xmpp_swift
import Collections
import Foundation
import SwiftUI

struct ConversationScreen: View {
    @Environment(\.router) var router
    @StateObject private var keyboardObserver = KeyboardObserver()

    private let incrementalListBuilder = IncrementalListBuilder()
    private let statusText = L10n.Chat.Status.LastSeen.recently

    @State private var listAction: InfiniteViewAction?
    @State private var pendingScrollToBottomAfterSend = false
    @State private var conversation: Conversation?
    @State private var loadingState: ConversationState.LoadingState = .idle
    @State private var currentUserJid: String?
    @State private var messages: OrderedSet<Message> = []
    @State private var replyToMessage: Message?
    @State private var maxAttachmentSizeBytes: Int?
    @State private var inputHeight: CGFloat = 0
    @State private var keyboardHeight: CGFloat = 0
    @State private var bottomSafeAreaInset: CGFloat = 0
    @State private var isAtBottom = true
    @State private var hasObservedValidViewport = false
    @State private var didPerformInitialScroll = false
    @State private var presentation: ConversationPresentation = .empty
    @State private var isAttachmentErrorAlertPresented = false

    var body: some View {
        Group {
            if loadingState == .empty {
                ConversationEmptyScreen()
            } else {
                ConversationList(
                    conversationID: conversation?.id,
                    items: presentation.items,
                    edgeInsets: listEdgeInsets,
                    isLoadingHistory: loadingState == .loadingHistory,
                    canLoadPreviousPage: canLoadPreviousPage,
                    onLoadPreviousPage: handleLoadPreviousPage,
                    onViewportChanged: handleViewportChanged,
                    action: $listAction,
                    contentBuilder: contentBuilder
                )
            }
        }
        .gradientBackground()
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar { toolbarContent }
        .simultaneousGesture(TapGesture().onEnded(hideKeyboard))
        .safeAreaInset(edge: .top) { if !isChatSecure { ConversationEncryptionWarningView() } }
        .overlay(alignment: .bottom) { ConversationBottomFadeOverlay(height: bottomOverlayHeight + 24) }
        .overlay(alignment: .bottom) { bottomOverlay }
        .overlay(alignment: .bottomTrailing) { jumpToLatestButton }
        .task(observeStore)
        .onChange(of: keyboardObserver.height) { _, height in
            updateKeyboardHeight(height)
            refreshBottomSafeAreaInset()
        }
        .ignoresSafeArea(.keyboard)
        .ignoresSafeArea(edges: .bottom)
    }
}

private extension ConversationScreen {
    @ToolbarContentBuilder
    var toolbarContent: some ToolbarContent {
        SharedNavBarButton(placement: .navigation, image: Image(systemName: "chevron.left")) {
            router.dismissScreen()
            Task { await appStore.send(.conversation(.clearCurrent)) }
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
            .onTapGesture(perform: showConversationSettings)
        }

        SharedToolbarAvatarView(iconType: .charCircle(conversation?.participantJid ?? "")) {
            hideKeyboard()
            showConversationSettings()
        }
    }

    @ViewBuilder
    var bottomOverlay: some View {
        ConversationBottomOverlay(
            loadingState: $loadingState,
            isChatSecure: isChatSecure,
            maxAttachmentSizeBytes: maxAttachmentSizeBytes,
            replyToMessage: replyToMessage,
            bottomMargin: UIConstants.smallPadding,
            keyboardHeight: keyboardHeight,
            bottomSafeAreaInset: bottomSafeAreaInset,
            onSendRequested: { pendingScrollToBottomAfterSend = true },
            onSendText: sendText,
            onClearReplyTarget: clearReplyTarget,
            onHeightChange: updateInputHeight
        )
    }

    @ViewBuilder
    var jumpToLatestButton: some View {
        if !isAtBottom {
            Button { requestScrollToBottom(animated: true) } label: {
                Image(systemName: "arrow.down")
                    .foregroundStyle(Color.Material.Elements.active)
                    .frame(width: 44, height: 44)
                    .materialBackground(cornerRadius: UIConstants.bigCornerRadius)
            }
            .padding(.trailing, UIConstants.defaultPadding)
            .padding(.bottom, bottomOverlayHeight + UIConstants.smallPadding)
            .animation(.easeOut(duration: 0.2), value: isAtBottom)
            .animation(.easeOut(duration: 0.25), value: bottomOverlayHeight)
        }
    }

    var isChatSecure: Bool {
        guard let conversation, let currentUserJid else { return true }
        let unsecured = UserData.Chats.List.unsecuredChats[currentUserJid]?.contains(conversation.participantJid) ?? false
        return UserData.General.Security.encryptionEnabled && !unsecured
    }

    var firstHistoryAnchor: MessageAnchor? { presentation.items.lazy.compactMap(\.messageAnchor).first }
    var bottomOverlayHeight: CGFloat { inputHeight + keyboardHeight + bottomSafeAreaInset + UIConstants.smallPadding }
    var listEdgeInsets: EdgeInsets { EdgeInsets(top: 0, leading: 0, bottom: bottomOverlayHeight, trailing: 0) }

    var canLoadPreviousPage: Bool {
        didPerformInitialScroll
            && conversation != nil
            && !presentation.items.isEmpty
            && loadingState != .loadingInitial
            && loadingState != .empty
    }

    var canPerformInitialScroll: Bool {
        !didPerformInitialScroll && hasObservedValidViewport && inputHeight > 0 && !presentation.items.isEmpty
    }
}

private extension ConversationScreen {
    func observeStore() async {
        refreshBottomSafeAreaInset()
        for await state in await appStore.stateStream() { applyStoreState(state) }
    }

    func applyStoreState(_ state: AppState) {
        let conversationChanged = conversation?.id != state.conversation.current?.id
        let messagesChanged = messages != state.conversation.messages
        let replyChanged = replyToMessage != state.conversation.replyToMessage

        if conversationChanged { resetScrollLifecycle() }

        currentUserJid = state.accounts.list.first(where: \.isSelected)?.bareJidStr
        conversation = state.conversation.current
        loadingState = state.conversation.loadingState
        messages = state.conversation.messages
        replyToMessage = state.conversation.replyToMessage
        maxAttachmentSizeBytes = state.login.maxAttachmentSizeBytes

        if conversationChanged || messagesChanged {
            rebuildPresentation()
        } else if replyChanged {
            tryPerformInitialScrollIfNeeded()
        }

        handleAttachmentErrorTransition(to: state.conversation.attachmentError)
    }

    func rebuildPresentation() {
        let next = incrementalListBuilder.build(
            messages: messages,
            conversation: conversation,
            existingRowsById: presentation.rowsById
        )
        let nextIDs = next.items.map(\.id)
        let currentIDs = presentation.items.map(\.id)
        presentation = nextIDs == currentIDs ? ConversationPresentation(items: presentation.items, rowsById: next.rowsById) : next

        if pendingScrollToBottomAfterSend {
            pendingScrollToBottomAfterSend = false
            requestScrollToBottom(animated: false)
        } else {
            tryPerformInitialScrollIfNeeded()
        }
    }

    func handleAttachmentErrorTransition(to newValue: AttachmentError?) {
        guard newValue != nil else {
            isAttachmentErrorAlertPresented = false
            return
        }
        guard !isAttachmentErrorAlertPresented else { return }
        showAttachmentErrorAlert()
    }

    func resetScrollLifecycle() {
        hasObservedValidViewport = false
        didPerformInitialScroll = false
        isAtBottom = true
        pendingScrollToBottomAfterSend = false
        listAction = nil
    }
}

private extension ConversationScreen {
    @ViewBuilder
    func contentBuilder(for item: ConversationListItem) -> some View {
        switch item {
        case .dateHeader(_, let date):
            ConversationSectionHeaderView(date: date)
        case .message(let id, _):
            if let rowModel = presentation.rowsById[id], let conversation {
                ConversationMessageRow(
                    message: rowModel.message,
                    previousMessage: rowModel.previousMessage,
                    nextMessage: rowModel.nextMessage,
                    isGroupChat: conversation.type == .group,
                    senderDisplayName: rowModel.senderDisplayName
                )
            }
        }
    }

    func handleViewportChanged(_ viewport: ConversationListViewport) {
        isAtBottom = viewport.isAtBottom
        hasObservedValidViewport = hasObservedValidViewport || viewport.hasValidViewport
        tryPerformInitialScrollIfNeeded()
    }

    func handleLoadPreviousPage() async -> Bool {
        guard canLoadPreviousPage,
              let dialogId = conversation?.id,
              let anchor = firstHistoryAnchor
        else { return false }

        await appStore.send(.conversation(.getMessages(dialogId: dialogId, anchor: anchor, anchorType: .backward)))
        return true
    }

    func tryPerformInitialScrollIfNeeded() {
        guard canPerformInitialScroll else { return }
        didPerformInitialScroll = true
        DispatchQueue.main.async {
            guard self.didPerformInitialScroll, !self.presentation.items.isEmpty else { return }
            self.requestScrollToBottom(animated: false)
        }
    }

    func requestScrollToBottom(animated: Bool) { listAction = .bottom(animated: animated) }

    func sendText(_ text: String) {
        Task { await appStore.send(.conversation(.sendText(text))) }
    }

    func clearReplyTarget() {
        Task { await appStore.send(.conversation(.clearReplyTarget)) }
    }
}

private extension ConversationScreen {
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
        isAttachmentErrorAlertPresented = true
        router.showAlert(
            .alert,
            title: L10n.Conversation.Attachment.errorTitle,
            subtitle: L10n.Conversation.Attachment.errorMessage,
            alert: {
                Button(role: .cancel) {
                    isAttachmentErrorAlertPresented = false
                    Task { await appStore.send(.conversation(.clearAttachmentError)) }
                } label: {
                    Text(L10n.Global.cancel)
                }
            }
        )
    }

    func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    func updateInputHeight(_ value: CGFloat) {
        guard abs(inputHeight - value) > 0.5 else { return }
        inputHeight = value
        tryPerformInitialScrollIfNeeded()
    }

    func updateKeyboardHeight(_ value: CGFloat) {
        guard abs(keyboardHeight - value) > 0.5 else { return }
        keyboardHeight = value
    }

    func refreshBottomSafeAreaInset() {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let window = scene.windows.first(where: \.isKeyWindow)
        else { return }

        let value = window.safeAreaInsets.bottom
        guard abs(bottomSafeAreaInset - value) > 0.5 else { return }
        bottomSafeAreaInset = value
    }
}

private struct ConversationBottomOverlay: View {
    @Binding var loadingState: ConversationState.LoadingState
    let isChatSecure: Bool
    let maxAttachmentSizeBytes: Int?
    let replyToMessage: Message?
    let bottomMargin: CGFloat
    let keyboardHeight: CGFloat
    let bottomSafeAreaInset: CGFloat
    let onSendRequested: () -> Void
    let onSendText: (String) -> Void
    let onClearReplyTarget: () -> Void
    let onHeightChange: (CGFloat) -> Void

    var body: some View {
        ConversationTextInput(
            loadingState: $loadingState,
            isChatSecure: isChatSecure,
            maxAttachmentSizeBytes: maxAttachmentSizeBytes,
            replyToMessage: replyToMessage,
            onSendRequested: onSendRequested,
            onSendText: onSendText,
            onClearReplyTarget: onClearReplyTarget,
            onHeightChange: onHeightChange
        )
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
