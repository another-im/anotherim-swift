import SwiftUI

/// The list's rows.
extension ChatScreen {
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
                        showForward([message])
                    }
                },
                onDelete: {
                    confirmDelete([message])
                },
                onPlaintextFallback: {
                    confirmSendUnencrypted(message)
                },
                onCopy: {
                    viewModel.copyBody(message)
                },
                authors: viewModel.room?.authors ?? RoomAuthorsModel.none,
                isGroupChat: viewModel.isGroupChat,
                canModerate: viewModel.canModerate(message),
                canDeleteForMe: viewModel.canDeleteForMe(message),
                canMessagePrivately: viewModel.room?.authors.realJID(forNick: message.nick) != nil,
                onMention: {
                    viewModel.mention(message.nick)
                    isInputFocused = true
                },
                reactorName: viewModel.reactorName,
                onMessagePrivately: {
                    if let jid = viewModel.room?.authors.realJID(forNick: message.nick) {
                        openPrivateChat(jid)
                    }
                },
                onModerate: {
                    moderatingMessage = message
                },
                onOpenAuthor: {
                    guard viewModel.isGroupChat, !message.nick.isEmpty else { return }
                    showMemberCard(message.nick)
                },
                onShowReaders: { showReaders(container.config.readBy) },
                onAcceptInvite: {
                    viewModel.acceptInvite(message)
                },
                onDeclineInvite: {
                    viewModel.declineInvite(message)
                },
                onJoinCall: { video in
                    if viewModel.joinCall(from: message, video: video) {
                        showGroupCall()
                    }
                },
                onDeclineCall: {
                    viewModel.declineCall(message)
                },
                callBack: viewModel.callBack,
                onShowHistory: {
                    Task { @MainActor in
                        await Task.yield()
                        historyMessage = message
                    }
                },
                canPin: ChatPinsModel.canPin(message),
                onTogglePin: {
                    if container.config.isPinned { viewModel.pins.unpin(message) } else { viewModel.pins.pin(message) }
                },
                onToggleSelection: {
                    isInputFocused = false
                    viewModel.selection.toggle(message)
                },
                canReport: ReportRequest.offers(message, chat: viewModel.peer, account: viewModel.owner, isRoom: viewModel.isGroupChat),
                onReport: {
                    report(message)
                },
                replyTarget: viewModel.replyTarget(for: message)
            )
            // A cell's hosting configuration starts from an environment of its own.
            .environment(\.chatCardActions, .chat(router: router, chatPane: chatPane, env: env, owner: viewModel.owner))
            .environment(\.attachmentStates, viewModel.attachmentStates)

        case .unreadableRun(let run):
            ChatUnreadableRunRow(run: run)

        case .notice(let notice):
            ChatNoticeRow(notice: notice)

        case .daySeparator(let separator):
            ChatDayRow(title: separator.title)

        case .newMessages:
            ChatNewMessagesRow()
        }
    }
}
