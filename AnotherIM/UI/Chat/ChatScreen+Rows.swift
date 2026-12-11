import SwiftUI

/// The list's rows and a message's menu.
extension ChatScreen {
    @ViewBuilder
    func cellContent(_ item: ChatScreenItem) -> some View {
        switch item {
        case .message(let container):
            ChatMessageRow(container: withNickMentions(container), context: rowContext)
                // a cell's hosting configuration starts from an environment of its own
                .environment(\.chatCardActions, .chat(router: router, chatPane: chatPane, env: env, owner: viewModel.owner))
                .environment(\.attachmentStates, viewModel.attachmentStates)
                .environment(\.openURL, OpenURLAction(handler: openBodyLink))
                .environment(\.chatAudio, viewModel.audio)
                .environment(\.showInChat) { viewModel.goto(timestamp: $0) }
                .environment(\.chatAutoFetchesAsContact, ChatViewModel.autoFetchesAsContact(viewModel.entry))

        case .unreadableRun(let run):
            ChatUnreadableRunRow(run: run)
                .onAppear {
                    if run.asksHistory { env.historySync.askChat(viewModel.owner, chat: viewModel.chatJID) }
                }

        case .notice(let notice):
            let pinned = ChatPinsModel.pinnedTimestamp(of: notice.message)
            ChatNoticeRow(text: notice.text(peerName: viewModel.title), onTap: pinned > 0 ? { viewModel.goto(timestamp: pinned) } : nil)

        case .daySeparator(let separator):
            ChatDayRow(title: separator.title)

        case .newMessages:
            ChatNewMessagesRow()
        }
    }

    var rowContext: ChatRowContext {
        ChatRowContext(
            avatars: env.avatars,
            owner: viewModel.owner,
            chat: viewModel.peer,
            isGroupChat: viewModel.isGroupChat,
            authors: viewModel.room?.authors ?? .none,
            callBack: viewModel.callBack,
            canReply: viewModel.canReply,
            canReact: viewModel.canReact,
            canRetry: viewModel.canRetry,
            replyAuthor: viewModel.replyAuthorName(for:),
            replyTarget: viewModel.replyTarget(for:),
            reactorName: viewModel.reactorName,
            onReply: reply,
            onOpenReply: { viewModel.gotoReply($0) },
            onReact: { viewModel.react($0, on: $1) },
            onRetry: { viewModel.retry($0) },
            onOpenAuthor: { message in
                guard viewModel.isGroupChat, !message.nick.isEmpty else { return }
                showMemberCard(message.nick)
            },
            onToggleSelection: { message in
                isInputFocused = false
                viewModel.selection.toggle(message)
            },
            onMenu: { container, frame in
                menuTarget = ChatMenuTarget(container: container, frame: frame)
            },
            menuEntries: menuEntries,
            onAcceptInvite: { viewModel.acceptInvite($0) },
            onDeclineInvite: { viewModel.declineInvite($0) },
            onJoinCall: { message, video in
                if viewModel.joinCall(from: message, video: video) { showCall(for: message) }
            },
            onDeclineCall: { viewModel.declineCall($0) }
        )
    }

    /// the call screen of a call joined from its invite: a voice channel's own, else the group call
    func showCall(for message: TackyMessage) {
        if let invite = message.callInvite, invite.voice { showVoiceCall(channel: invite.room) } else { showGroupCall() }
    }

    /// a voice channel's call, joined from its invite; its Chat opens the channel's own chat
    func showVoiceCall(channel: String) {
        let owner = viewModel.owner
        router.showScreen(.fullScreenCover) { [env, router, chatPane] _ in
            Muc2VoiceCallScreen(env: env, owner: owner, channel: channel, title: env.muc2Voice.info(owner, channel)?.name ?? channel) {
                Task {
                    await env.muc2.openChannel(owner, channel: channel)
                    guard let peer = try? BareJID(RoomAddress.room(channel)) else { return }
                    router.showChat(in: chatPane, owner: owner, peer: peer, ChatViewModel(appEnv: env, owner: owner, peer: peer, isRoom: true))
                }
            }
        }
    }

    func reply(_ message: TackyMessage) {
        editingMessage = nil
        replyingToMessage = message
        isInputFocused = true
    }

    /// the lifted bubble and its menu, over everything
    @ViewBuilder
    var messageMenu: some View {
        if let target = menuTarget {
            ChatMessageMenuOverlay(target: target, context: rowContext, entries: menuEntries(target.container)) {
                menuTarget = nil
            }
        }
    }
}

// MARK: - The menu's lines

extension ChatScreen {
    /// A message's menu, in the order the old menu had it: the reactions, who read ours, Reply, a group's
    /// author lines, Retry, Edit and its history, Copy, Forward…, Select, Pin, then Delete, Delete for
    /// everyone and Report… each after a rule.
    func menuEntries(_ container: ChatMessageContainerItem) -> [KitMenuEntry] {
        let message = container.message
        let isOwn = message.call.map(\.outgoing) ?? message.isOutgoing
        var entries: [KitMenuEntry] = []
        if viewModel.canReact(message) {
            let mine = Set(message.reactions.filter { $0.value.mine }.map(\.key))
            entries.append(.custom("reactions", AnyView(ChatMenuReactions(
                mine: mine,
                onReact: { viewModel.react($0, on: message) },
                onMore: { later { reactionPickerMessage = message } }
            ))))
            entries.append(.separator("reactions"))
        }
        if isOwn, !container.config.readBy.isEmpty {
            let readBy = container.config.readBy
            entries.append(.custom("views", AnyView(ChatMenuViews(readBy: readBy, picture: viewsPicture(readBy)) { showReaders(readBy) })))
            entries.append(.separator("views"))
        }
        if viewModel.canReply(message) {
            entries.append(item("reply", String(localized: .chatMessageActionsReply), "arrowshape.turn.up.left") { reply(message) })
        }
        entries += authorEntries(message, isOwn: isOwn)
        if viewModel.canRetry(message) {
            if !message.error.isEmpty { entries.append(.custom("error", AnyView(KitMenuNote(text: message.error)))) }
            entries.append(item("retry", String(localized: .chatMessageActionsRetry), "paperplane.fill") { viewModel.retry(message) })
        }
        if viewModel.allowsPlaintextFallback(message) {
            entries.append(item("plaintext", String(localized: "Chat.message.actions.sendUnencrypted", defaultValue: "Send without encryption"), "lock.open") {
                confirmSendUnencrypted(message)
            })
        }
        if viewModel.canEdit(message) {
            entries.append(item("edit", editTitle(message), "pencil") {
                replyingToMessage = nil
                editingMessage = message
            })
        }
        if message.hasHistory {
            entries.append(item("history", String(localized: "Chat.message.actions.history", defaultValue: "Edit history"), "clock.arrow.circlepath") {
                later { historyMessage = message }
            })
        }
        if !message.retracted, !message.body.isEmpty {
            entries.append(item("copy", String(localized: .chatMessageActionsCopy), "document.on.document") { viewModel.copyBody(message) })
        }
        if let call = message.call {
            entries.append(item("copy", String(localized: .chatMessageActionsCopy), "document.on.document") {
                UIPasteboard.general.setPrivateString(call.text(at: message.date))
            })
        }
        if viewModel.canForward(message) {
            entries.append(item("forward", String(localized: "Chat.message.actions.forward", defaultValue: "Forward…"), "arrowshape.turn.up.right") {
                later { showForward([message]) }
            })
        }
        entries += fileEntries(message)
        entries += markEntries(container)
        entries += endEntries(message, isOwn: isOwn)
        return entries
    }

    /// a message of one file: its actions by the state its bubble last showed
    private func fileEntries(_ message: TackyMessage) -> [KitMenuEntry] {
        guard !message.retracted, message.attachments.count == 1, let attachment = message.attachments.first, !attachment.isSticker,
              let state = viewModel.attachmentStates.state(of: attachment.url)
        else { return [] }
        let service = { try? env.attachmentService() }
        let owner = viewModel.owner
        let chat = viewModel.peer
        let items = ChatAttachmentActions.items(
            attachment,
            state: state,
            open: nil,
            fetch: { Task { await service()?.fetch(attachment, account: owner, chat: chat, automatic: false) } },
            cancel: { Task { await service()?.cancel(attachment, account: owner) } },
            save: { file in saveToPhotos(file, isVideo: attachment.isVideo) },
            share: { file in later { shareFile = AttachmentFileItem(url: file) } },
            remove: { Task { await service()?.remove(attachment, account: owner) } }
        )
        return items.map { .item($0) }
    }

    private func saveToPhotos(_ file: URL, isVideo: Bool) {
        Task { @MainActor in
            do {
                try await AttachmentPhotoSaver.save(file, isVideo: isVideo)
                router.showStatusToast(.normal(iconName: "checkmark", title: String(localized: "Chat.Attachments.savedToPhotos", defaultValue: "Saved to Photos")))
            } catch {
                router.showStatusToast(.warning(title: error.localizedDescription))
            }
        }
    }

    private func authorEntries(_ message: TackyMessage, isOwn: Bool) -> [KitMenuEntry] {
        guard viewModel.isGroupChat, !isOwn, !message.nick.isEmpty, let room = viewModel.room else { return [] }
        var entries = [item("mention", String(localized: "Rooms.message.mention", defaultValue: "Mention"), "at") { mention(message.nick) }]
        if let jid = room.authors.realJID(forNick: message.nick) {
            entries.append(item("private", String(localized: "Rooms.message.private", defaultValue: "Message privately"), "bubble.left") { openPrivateChat(jid) })
        }
        entries.append(item("author", String(localized: "Rooms.message.author", defaultValue: "About \(message.nick)"), "person.crop.circle") {
            showMemberCard(message.nick)
        })
        return entries
    }

    private func markEntries(_ container: ChatMessageContainerItem) -> [KitMenuEntry] {
        let message = container.message
        var entries: [KitMenuEntry] = []
        if ChatSelectionModel.isSelectable(message) {
            entries.append(item("select", String(localized: "Chat.message.actions.select", defaultValue: "Select"), "checkmark.circle") {
                isInputFocused = false
                viewModel.selection.toggle(message)
            })
        }
        entries += pinEntries(message)
        return entries
    }

    /// pin for this account, and for both or everyone where we may: a choice under Pin when both are open
    private func pinEntries(_ message: TackyMessage) -> [KitMenuEntry] {
        let pins = viewModel.pinMenu(message)
        guard pins.canPin else { return [] }
        let pin = { (shared: Bool) in shared ? viewModel.pins.pinShared(message) : viewModel.pins.pin(message) }
        let unpin = { (shared: Bool) in shared ? asksUnpinShared = message : viewModel.pins.unpin(message) }
        var entries: [KitMenuEntry] = []
        let pinTitle = String(localized: "ChatsList.actions.pin", defaultValue: "Pin")
        if !pins.mine, !pins.shared, pins.canShare {
            entries.append(.item(KitMenuItem(id: "pin", title: pinTitle, systemImage: "pin", children: [
                item("pin.mine", String(localized: "Chat.pins.pinForMe", defaultValue: "Pin for me"), "pin") { pin(false) },
                item("pin.shared", ChatPinWords.pinShared(forEveryone: pins.forEveryone), "pin") { pin(true) }
            ])))
        } else if !pins.mine, !pins.shared {
            entries.append(item("pin", pinTitle, "pin") { pin(false) })
        }
        if pins.mine {
            let title = pins.shared || pins.canShare
                ? String(localized: "Chat.pins.unpinForMe", defaultValue: "Unpin for me")
                : String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin")
            entries.append(item("unpin.mine", title, "pin.slash") { unpin(false) })
        }
        if pins.shared, pins.canShare {
            entries.append(item("unpin.shared", ChatPinWords.unpinShared(forEveryone: pins.forEveryone), "pin.slash") { unpin(true) })
        }
        if pins.mine, !pins.shared, pins.canShare {
            entries.append(item("pin.shared", ChatPinWords.pinShared(forEveryone: pins.forEveryone), "pin") { pin(true) })
        }
        return entries
    }

    private func endEntries(_ message: TackyMessage, isOwn: Bool) -> [KitMenuEntry] {
        var entries: [KitMenuEntry] = [
            item("xml", String(localized: "Chat.message.actions.viewXML", defaultValue: "View XML"), "chevron.left.forwardslash.chevron.right") {
                later { xmlMessage = message }
            }
        ]
        if viewModel.canRetract(message) || viewModel.canDeleteForMe(message) {
            entries.append(.separator("delete"))
            entries.append(item("delete", String(localized: "Chat.message.actions.delete", defaultValue: "Delete"), "trash", role: .destructive) {
                confirmDelete([message])
            })
        }
        let moderates = viewModel.isGroupChat
            ? (viewModel.room?.authors.canModerate ?? false) && !isOwn && !message.retracted && message.call == nil
            : viewModel.canModerate(message)
        if moderates {
            entries.append(.separator("moderate"))
            entries.append(item("moderate", String(localized: "Rooms.message.moderate", defaultValue: "Delete for everyone"), "trash.slash", role: .destructive) {
                moderatingMessage = message
            })
        }
        if ReportRequest.offers(message, chat: viewModel.peer, account: viewModel.owner, isRoom: viewModel.isGroupChat) {
            entries.append(.separator("report"))
            entries.append(item("report", String(localized: "Report.action", defaultValue: "Report…"), "exclamationmark.bubble") { report(message) })
        }
        return entries
    }

    private func item(
        _ id: String,
        _ title: String,
        _ systemImage: String,
        role: KitMenuItem.Role = .normal,
        action: @escaping () -> Void
    ) -> KitMenuEntry {
        .item(KitMenuItem(id: id, title: title, systemImage: systemImage, role: role, action: action))
    }

    /// a file's words are its caption
    private func editTitle(_ message: TackyMessage) -> String {
        guard message.isCaptioned else { return String(localized: .chatMessageActionsEdit) }
        return message.body.isEmpty
            ? String(localized: "Chat.message.actions.addCaption", defaultValue: "Add caption")
            : String(localized: "Chat.message.actions.editCaption", defaultValue: "Edit caption")
    }

    private func viewsPicture(_ readBy: ChatReadBy) -> UIImage {
        let authors = viewModel.room?.authors ?? .none
        let faces = readBy.faces.compactMap { ChatReaderFace.of($0, authors: authors, avatars: env.avatars, owner: viewModel.owner) }
        return ChatReaderFaces.image(faces, side: SharedStyle.Fonts.element(ChatReaderFaces.side), scale: displayScale, colorScheme: colorScheme)
    }

    /// after the menu is down, so a sheet or a window opens over the chat and not over the closing menu
    private func later(_ action: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            action()
        }
    }

    /// a room member's `@nick` the sender's app sent as words only, marked as a mention (style guide 4в4)
    func withNickMentions(_ container: ChatMessageContainerItem) -> ChatMessageContainerItem {
        let mentions = viewModel.nickMentions(in: container.message.body)
        guard !mentions.isEmpty else { return container }
        var config = container.config
        config.nickMentions = mentions
        return ChatMessageContainerItem(message: container.message, config: config)
    }

    /// a link in a bubble's words: a mention opens the person, an `xmpp:` address the app's own links, the rest
    /// the system
    func openBodyLink(_ url: URL) -> OpenURLAction.Result {
        switch viewModel.linkTarget(url) {
        case .member(let nick):
            showMemberCard(nick)

        case .memberAddress(let jid):
            guard let room = viewModel.room, let member = room.mentionCandidates.first(where: { $0.jid == jid }) else { break }
            router.showModal {
                RoomMemberCard(room: room, nick: member.isPresent ? member.nick : "", memberJID: member.jid, onMention: { mention($0) })
            }

        case .contact(let jid):
            router.showScreen(.push) { _ in
                ContactInfoScreen(viewModel: .init(appEnv: env, owner: viewModel.owner, peerJID: jid))
            }

        case .xmpp(let link):
            env.links.receive(text: link)

        case .system:
            return .systemAction

        case .nothing:
            break
        }
        return .handled
    }
}
