import SwiftfulRouting
import SwiftUI
import UIKit

/// The chat page: the history list (`ScrollEngineListView` over the view
/// model's rows), the composer or the blocked gate, the header with the
/// call buttons and the menu (mute, pin, block, contact), the jump-to-latest
/// button, the older-page pill, and the sheets (reactions, forward).
struct ChatScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: ChatViewModel
    @FocusState private var isInputFocused: Bool

    @State private var inputHeight: CGFloat = 0
    @State private var securityStatusHeight: CGFloat = 0
    @State private var scrollCommand: ScrollEngineScrollCommand<ChatScreenItem.ID> = .none
    @State private var scrollCommandToken: UInt64 = 0
    @State private var isAtBottom = true
    @State private var editingMessage: TackyMessage?
    @State private var replyingToMessage: TackyMessage?
    @State private var reactionPickerMessage: TackyMessage?
    @State private var forwardingMessage: TackyMessage?

    init(viewModel: ChatViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        ScrollEngineListView(
            items: viewModel.items,
            cellContent: cellContent,
            isLoadingOlder: viewModel.isLoadingOlder,
            contentInsets: .init(
                top: SharedStyle.TopBar.height + securityStatusHeight,
                left: 0,
                bottom: inputHeight,
                right: 0
            ),
            scrollCommand: scrollCommand,
            scrollCommandToken: scrollCommandToken,
            onReachedTop: viewModel.loadOlder,
            onIsAtBottomChanged: { atBottom in
                isAtBottom = atBottom
                viewModel.setAtBottom(atBottom)
            }
        )
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .safeAreaInset(edge: .bottom, spacing: 0) {
            composer
        }
        .gradientBackground()
        .overlay(alignment: .top) {
            historyPill
                .padding(.top, SharedStyle.TopBar.height + securityStatusHeight + SharedStyle.Padding.small)
        }
        .overlay {
            if showsJumpButton {
                jumpButton
            }
        }
        .sharedTopBar(
            title: viewModel.title,
            subtitle: viewModel.subtitle,
            titleAction: showConversationInfo,
            background: .material(.ultraThinMaterial),
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        router.dismissScreen()
                    }
                )
            },
            trailing: {
                headerTrailing
            },
            expandable: { _ in
                securityStatusSurface
            }
        )
        .overlay {
            if viewModel.isInitialLoading && viewModel.items.isEmpty {
                ProgressView()
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.9), value: showsSecurityStatus)
        .onChange(of: showsSecurityStatus) { _, isVisible in
            guard !isVisible else { return }
            securityStatusHeight = 0
        }
        .onChange(of: viewModel.scrollRequest) { _, request in
            guard let request else { return }
            scrollCommand = .scrollToItem(
                id: ChatScreenItem.messageID(request.timestamp),
                position: .center,
                animated: true
            )
            scrollCommandToken &+= 1
        }
        .onChange(of: viewModel.lastError) { _, error in
            guard let error else { return }
            router.showStatusToast(.warning(title: error))
            viewModel.clearLastError()
        }
        .onChange(of: viewModel.isBlocked) { _, blocked in
            if blocked {
                editingMessage = nil
                replyingToMessage = nil
                isInputFocused = false
            }
        }
        .sheet(item: $reactionPickerMessage) { message in
            ChatReactionPicker(
                selectedReactions: Set(message.reactions.filter { $0.value.mine }.map(\.key)),
                onSelect: { reaction in
                    viewModel.react(reaction, on: message)
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $forwardingMessage) { message in
            ChatForwardPicker(
                owner: viewModel.owner,
                loadTargets: viewModel.forwardTargets,
                onForward: { targets in
                    viewModel.forward(message, to: targets)
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .task {
            await env.avatars.request(viewModel.peer, account: viewModel.owner)
            await viewModel.start()
        }
        .onDisappear {
            viewModel.stop()
        }
    }
}

// MARK: - Rows
private extension ChatScreen {
    @ViewBuilder
    func cellContent(_ item: ChatScreenItem) -> some View {
        switch item {
        case .message(let container):
            let message = container.message
            ChatScreenViewMessage(
                avatars: env.avatars,
                owner: viewModel.owner,
                chat: viewModel.peer,
                container: container,
                canRetry: viewModel.canRetry(message),
                canReply: viewModel.canReply(message),
                canReact: viewModel.canReact(message),
                canEdit: viewModel.canEdit(message),
                canRetract: viewModel.canRetract(message),
                canForward: viewModel.canForward(message),
                allowsPlaintextFallback: viewModel.allowsPlaintextFallback(message),
                replyAuthor: viewModel.replyAuthorName(for: message),
                onRetry: {
                    viewModel.retry(message)
                },
                onReply: {
                    editingMessage = nil
                    replyingToMessage = message
                    isInputFocused = true
                },
                onOpenReply: {
                    viewModel.gotoReply(message)
                },
                onReact: { emoji in
                    viewModel.react(emoji, on: message)
                },
                onMoreReactions: {
                    Task { @MainActor in
                        await Task.yield()
                        reactionPickerMessage = message
                    }
                },
                onEdit: {
                    replyingToMessage = nil
                    editingMessage = message
                },
                onForward: {
                    Task { @MainActor in
                        await Task.yield()
                        forwardingMessage = message
                    }
                },
                onRetract: {
                    confirmRetract(message)
                },
                onPlaintextFallback: {
                    viewModel.sendUnencrypted(message)
                },
                onCopy: {
                    viewModel.copyBody(message)
                }
            )

        case .daySeparator(let separator):
            ChatScreenRowViewDateSeparator(separator: separator)
        }
    }
}

// MARK: - Composer and header
private extension ChatScreen {
    @ViewBuilder
    var composer: some View {
        Group {
            if viewModel.isBlocked {
                ChatBlockedGate {
                    Task { await viewModel.unblock() }
                }
            } else {
                VStack(spacing: SharedStyle.Spacing.small) {
                    if !viewModel.pendingUploads.isEmpty {
                        ChatPendingUploadsView(
                            uploads: viewModel.pendingUploads,
                            onRetry: { upload in Task { await viewModel.retryUpload(upload) } },
                            onDismiss: { upload in Task { await viewModel.dismissUpload(upload) } }
                        )
                    }
                    ChatScreenInputBox(
                        isFocused: $isInputFocused,
                        text: draftBinding,
                        isEnabled: viewModel.canSend,
                        canAttach: viewModel.canAttach,
                        allowsFileAttachments: env.attachmentSettings.accessFromFiles,
                        autofocusAllowed: env.interfaceSettings.chatAutofocus,
                        attachmentLimit: 8,
                        editingMessage: editingMessage,
                        replyingToMessage: replyingToMessage,
                        replyAuthorName: { _ in viewModel.title },
                        encryptionEnabled: viewModel.encryptionSwitch,
                        onToggleEncryption: viewModel.toggleEncryption,
                        onOpenSecurity: showEncryptionDetails,
                        onCancelEditing: {
                            editingMessage = nil
                        },
                        onCancelReplying: {
                            replyingToMessage = nil
                        },
                        onAddAttachments: viewModel.sendAttachments,
                        onPickerError: viewModel.reportAttachmentPickerError,
                        onEdit: viewModel.edit,
                        onSend: { text, replyTo in
                            await viewModel.sendMessage(text, replyTo: replyTo)
                        }
                    )
                }
            }
        }
        .padding(.horizontal, SharedStyle.Padding.default)
        .padding(.vertical, SharedStyle.Padding.small)
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.size.height
        } action: { newHeight in
            inputHeight = newHeight
        }
    }

    /// The composer's words, edited through the view model so the draft rule hears every keystroke.
    var draftBinding: Binding<String> {
        Binding(
            get: { viewModel.draftText },
            set: { viewModel.setDraftText($0) }
        )
    }

    var headerTrailing: some View {
        HStack(spacing: SharedStyle.Spacing.small) {
            if viewModel.canCall {
                SharedTopBarButton(image: Image(systemName: "phone")) {
                    viewModel.startCall(video: false)
                }
                .accessibilityLabel(String(localized: .contactInfoActionAudioCall))
                SharedTopBarButton(image: Image(systemName: "video")) {
                    viewModel.startCall(video: true)
                }
                .accessibilityLabel(String(localized: .contactInfoActionVideoCall))
            }

            Menu {
                headerMenu
            } label: {
                SharedAvatarView(
                    iconType: env.avatars.iconType(for: viewModel.peer, account: viewModel.owner),
                    iconSize: .medium,
                    letterSource: viewModel.isSelfChat ? nil : viewModel.title
                )
            }
        }
    }

    /// The chat header's menu: the same Mute / Unmute entries as the row's (NOTIFY.md §2).
    @ViewBuilder
    var headerMenu: some View {
        Button(
            viewModel.isSelfChat
                ? String(localized: "Chat.header.account", defaultValue: "Account")
                : String(localized: .contactInfoTitle),
            systemImage: "person.crop.circle",
            action: showConversationInfo
        )

        Button(
            viewModel.isPinned
                ? String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin")
                : String(localized: "ChatsList.actions.pin", defaultValue: "Pin"),
            systemImage: viewModel.isPinned ? "pin.slash" : "pin"
        ) {
            Task { await viewModel.setPinned(!viewModel.isPinned) }
        }

        if !viewModel.isSelfChat {
            MuteMenuContent(
                isMuted: viewModel.isMuted,
                onMute: { choice in
                    Task { await viewModel.mute(choice) }
                },
                onUnmute: {
                    Task { await viewModel.unmute() }
                }
            )

            if viewModel.supportsOMEMO {
                Button(String(localized: .omemoSecurityTitle), systemImage: "key", action: showEncryptionDetails)
            }

            Divider()

            if viewModel.isBlocked {
                Button(
                    String(localized: "ChatsList.actions.unblock", defaultValue: "Unblock contact"),
                    systemImage: "hand.raised.slash"
                ) {
                    Task { await viewModel.unblock() }
                }
            } else {
                Button(
                    String(localized: "ChatsList.actions.block"),
                    systemImage: "hand.raised.fill",
                    role: .destructive,
                    action: confirmBlock
                )
            }
        }
    }

    var showsSecurityStatus: Bool {
        viewModel.securityState?.isShown == true
    }

    @ViewBuilder
    var securityStatusSurface: some View {
        if showsSecurityStatus, let state = viewModel.securityState {
            ChatScreenSecurityStatusView(
                state: state,
                action: showEncryptionDetails
            )
            .transition(.move(edge: .top).combined(with: .opacity))
            .onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.height
            } action: { newHeight in
                securityStatusHeight = newHeight
            }
        }
    }

    /// C1: the "older" pill -- Loading, Offline, or the error with Retry.
    @ViewBuilder
    var historyPill: some View {
        if let error = viewModel.historyError {
            HStack(spacing: SharedStyle.Spacing.small) {
                Image(systemName: "exclamationmark.triangle")
                Text(error)
                    .lineLimit(1)
                Button(String(localized: .globalRetry), action: viewModel.retry)
                    .buttonStyle(.borderless)
            }
            .font(SharedStyle.Fonts.sub1)
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .padding(.horizontal, SharedStyle.Padding.medium)
            .padding(.vertical, 6)
            .materialBackground(cornerRadius: SharedStyle.CornerRadius.big)
        } else if viewModel.isLoadingOlder, !viewModel.items.isEmpty {
            ProgressView()
                .controlSize(.small)
                .padding(8)
                .materialBackground(cornerRadius: SharedStyle.CornerRadius.big)
        }
    }

    var showsJumpButton: Bool {
        !isAtBottom || !viewModel.atTail
    }

    /// Jump to latest: a scroll when the window holds the tail, a reload from the newest page when it left it.
    var jumpButton: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                Button {
                    if viewModel.atTail {
                        scrollCommand = .scrollToBottom(animated: true)
                        scrollCommandToken &+= 1
                    } else {
                        viewModel.resetToBottom()
                        scrollCommand = .scrollToBottom(animated: false)
                        scrollCommandToken &+= 1
                    }
                } label: {
                    Image(systemName: "arrow.down")
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                        .frame(width: 44, height: 44)
                        .materialBackground(cornerRadius: SharedStyle.CornerRadius.big)
                }
                .padding(.trailing, SharedStyle.Padding.medium)
                .padding(.bottom, inputHeight + SharedStyle.Padding.small)
            }
        }
    }
}

// MARK: - Navigation and confirmations
private extension ChatScreen {
    func showConversationInfo() {
        isInputFocused = false

        if viewModel.isSelfChat {
            guard let account = env.accounts.first(where: { $0.bareJID == viewModel.owner }) else { return }
            router.showScreen(.push) { _ in
                AccountSettingsScreen(
                    viewModel: AccountSettingsViewModel(appEnv: env, account: account)
                )
            }
            return
        }

        router.showScreen(.push) { _ in
            ContactInfoScreen(viewModel: .init(
                appEnv: env,
                owner: viewModel.owner,
                peerJID: viewModel.peer
            ))
        }
    }

    func showEncryptionDetails() {
        guard viewModel.supportsOMEMO else { return }
        router.showScreen(.fullScreenCover) { _ in
            ChatOMEMOSecuritySheet(
                env: env,
                owner: viewModel.owner,
                peer: viewModel.peer
            )
        }
    }

    /// C4: a retraction is confirmed.
    func confirmRetract(_ message: TackyMessage) {
        router.showAlert(
            .alert,
            title: String(localized: "Chat.message.actions.delete", defaultValue: "Delete"),
            subtitle: String(localized: "Chat.message.delete.message", defaultValue: "The message will be retracted for everyone in this chat.")
        ) {
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
            Button(role: .destructive) {
                viewModel.retract(message)
            } label: {
                Text(String(localized: "Chat.message.actions.delete", defaultValue: "Delete"))
            }
        }
    }

    /// NOTIFY.md §4: Block is confirmed.
    func confirmBlock() {
        router.showAlert(
            .alert,
            title: String(localized: "ChatsList.actions.block"),
            subtitle: String(localized: "ChatsList.block.message", defaultValue: "Messages and calls from this contact will be refused by the server.")
        ) {
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
            Button(role: .destructive) {
                Task { await viewModel.block() }
            } label: {
                Text(String(localized: "ChatsList.actions.block"))
            }
        }
    }
}

// MARK: - Forward picker
/// C7: the account's chats, Saved messages first, with a search; every
/// ticked chat gets one `message forward` in list order.
struct ChatForwardPicker: View {
    @Environment(\.dismiss) private var dismiss

    let owner: BareJID
    let loadTargets: @MainActor () async -> [ChatEntry]
    let onForward: ([String]) -> Void

    @State private var entries: [ChatEntry] = []
    @State private var selected: Set<String> = []
    @State private var query = ""
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView()
                } else if filtered.isEmpty {
                    ContentUnavailableView(String(localized: .chatsListSearchEmptyTitle), systemImage: "magnifyingglass")
                } else {
                    List(filtered) { entry in
                        Button {
                            if selected.contains(entry.jid) {
                                selected.remove(entry.jid)
                            } else {
                                selected.insert(entry.jid)
                            }
                        } label: {
                            HStack {
                                Text(name(of: entry))
                                    .foregroundStyle(SharedStyle.Colors.Text.main)
                                    .lineLimit(1)
                                Spacer()
                                if selected.contains(entry.jid) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                                } else {
                                    Image(systemName: "circle")
                                        .foregroundStyle(SharedStyle.Colors.Elements.inactive)
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .searchable(text: $query)
            .navigationTitle(String(localized: "Chat.message.actions.forward", defaultValue: "Forward…"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: .globalCancel)) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Chat.forward.send", defaultValue: "Send")) {
                        onForward(entries.map(\.jid).filter { selected.contains($0) })
                        dismiss()
                    }
                    .disabled(selected.isEmpty)
                }
            }
        }
        .task {
            entries = await loadTargets()
            isLoading = false
        }
    }

    private var filtered: [ChatEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return entries }
        return entries.filter { name(of: $0).lowercased().contains(needle) || $0.jid.lowercased().contains(needle) }
    }

    private func name(of entry: ChatEntry) -> String {
        if entry.selfChat || entry.bareJID == owner.rawValue {
            return String(localized: .chatsListSelfNotes)
        }
        if !entry.name.isEmpty { return entry.name }
        return (try? BareJID(chat: entry.jid))?.localpart ?? entry.bareJID
    }
}
