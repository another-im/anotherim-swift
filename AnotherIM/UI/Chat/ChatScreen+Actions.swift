import SwiftfulRouting
import SwiftUI

/// What the chat does beyond drawing: a group's prompts and sheets, the pages it opens, the confirmations.
extension ChatScreen {
    /// What a group chat adds to the page (GROUPCHATS-SPEC.md §5.4): its
    /// toasts, the CAPTCHA and occupant sheets, the rejoin and moderation
    /// prompts. Apart from the page's own chain, so neither grows too long
    /// for the type checker.
    func roomPresentation(_ content: some View) -> some View {
        content
            .onChange(of: viewModel.room?.lastError) { _, error in
                guard let error else { return }
                router.showStatusToast(.warning(title: error))
                viewModel.room?.lastError = nil
            }
            .onChange(of: viewModel.room?.toast) { _, toast in
                guard let toast else { return }
                router.showStatusToast(.normal(iconName: "person.3", title: toast))
                viewModel.room?.toast = nil
            }
            .onChange(of: viewModel.room?.didForget) { _, forgot in
                if forgot == true { close() }
            }
            .sheet(isPresented: captchaBinding) {
                if let room = viewModel.room, let challenge = room.captcha {
                    RoomCaptchaSheet(challenge: challenge, onAnswer: { values in
                        Task { await room.answerCaptcha(values) }
                    }, onCancel: {
                        Task { await room.cancelCaptcha() }
                    })
                }
            }
            .reportSheet($reportRequest)
            .alert(
                rejoinPrompt == .passwordRequired
                    ? String(localized: "Rooms.join.password", defaultValue: "Password")
                    : String(localized: "Rooms.nick.title", defaultValue: "Your nickname in this group"),
                isPresented: Binding(get: { rejoinPrompt != nil }, set: { if !$0 { rejoinPrompt = nil } })
            ) {
                if rejoinPrompt == .passwordRequired {
                    SecureField(String(localized: "Rooms.join.password", defaultValue: "Password"), text: $rejoinText)
                } else {
                    TextField(String(localized: "Rooms.nick.placeholder", defaultValue: "Nickname"), text: $rejoinText)
                }
                Button(.globalCancel, role: .cancel) {}
                Button(String(localized: "Rooms.gate.join", defaultValue: "Join")) {
                    guard let room = viewModel.room else { return }
                    let text = rejoinText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let isPassword = rejoinPrompt == .passwordRequired
                    Task {
                        if isPassword {
                            await room.rejoin(password: text)
                        } else if !text.isEmpty {
                            await room.rejoin(nick: text)
                        }
                    }
                }
            } message: {
                Text(rejoinPrompt == .passwordRequired
                    ? rejoinPrompt?.message ?? ""
                    : "")
            }
            .alert(
                String(localized: "Rooms.message.moderate", defaultValue: "Delete for everyone"),
                isPresented: Binding(get: { moderatingMessage != nil }, set: { if !$0 { moderatingMessage = nil } })
            ) {
                TextField(String(localized: "Rooms.reason.placeholder", defaultValue: "Reason (optional)"), text: $moderationReason)
                Button(.globalCancel, role: .cancel) {
                    moderationReason = ""
                }
                Button(String(localized: "Rooms.message.moderate", defaultValue: "Delete for everyone"), role: .destructive) {
                    if let message = moderatingMessage {
                        viewModel.moderate(message, reason: moderationReason)
                    }
                    moderationReason = ""
                }
            } message: {
                Text(String(localized: "Rooms.message.moderate.message", defaultValue: "The message will be removed for everyone in the group"))
            }
    }
}

extension ChatScreen {
    /// Back off the chat: its pane emptied when it is the pane's, else popped.
    func close() {
        if isChatPaneRoot {
            chatPane?.close()
        } else {
            router.dismissScreen()
        }
    }

    /// Settings' "Ask to be a contact before messaging", or a bounce (ChatPresenceGate.swift).
    var presenceGate: ChatPresenceGateState {
        .state(
            standing: viewModel.subscriptionStanding,
            isRoom: viewModel.isGroupChat,
            isSelfChat: viewModel.isSelfChat,
            bounced: viewModel.strangerBounced,
            askFirst: env.privacySettings.isOn(.contactsFirst),
            behindGateway: viewModel.isBehindGateway
        )
    }

    /// The composer's words, edited through the view model so the draft rule hears every keystroke.
    var draftBinding: Binding<String> {
        Binding(
            get: { viewModel.draftText },
            set: { viewModel.setDraftText($0) }
        )
    }

    func showScheduledMessages() {
        router.showScreen(.sheet) { _ in
            ChatScheduledPage(schedule: viewModel.schedule, chatName: viewModel.title)
        }
    }

    /// Swiped away, the sheet only goes: the join still waits, and the
    /// gate's Verify… brings it back (anotherim-js views/room-gate.ts); its
    /// Cancel is what gives the join up.
    var captchaBinding: Binding<Bool> {
        Binding(
            get: { viewModel.room.map { $0.captcha != nil && !$0.isCaptchaHidden } ?? false },
            set: { shown in
                if !shown { viewModel.room?.hideCaptcha() }
            }
        )
    }

    /// The chat's info: the wide window's panel opened or shut, beside the
    /// chat or over its right side, else the modal over the window.
    func showConversationInfo() {
        isInputFocused = false
        if isChatPaneRoot, let chatPane {
            chatPane.toggleInfo()
            return
        }
        if viewModel.isSelfChat, !env.accounts.contains(where: { $0.bareJID == viewModel.owner }) { return }
        router.showModal(chat: viewModel) { [viewModel, env] in
            ChatInfoPage(chat: viewModel, env: env, onMention: mention)
        }
    }

    /// The OMEMO keys: their modal over the window, the info panel (open
    /// or not) left as it is.
    func showEncryptionDetails() {
        let subject: EncryptionPageSubject
        if let room = viewModel.room {
            subject = .room(room)
        } else {
            guard viewModel.supportsOMEMO else { return }
            subject = .contact(owner: viewModel.owner, peer: viewModel.peer)
        }
        isInputFocused = false
        router.showEncryption(subject, env: env, from: nil, isWideWindow: isWideWindow)
    }

    /// The gate's main button: Join, Try again, Verify… or Ask to write.
    func openGate(_ gate: RoomPresentation.Gate, room: RoomViewModel) {
        switch gate.kind {
        case .visitor:
            Task { await room.requestVoice() }

        case .verify:
            room.showCaptcha()

        case .destroyed:
            break

        case .joinFailed, .notJoined:
            rejoin(room)
        }
    }

    /// Back into the room: a refusal that wants a password asks for it
    /// first (§3.2); one over the nick is answered by the gate's own
    /// "Change my nickname…", so Try again tries the same.
    func rejoin(_ room: RoomViewModel) {
        if room.state.joinFailure == .passwordRequired {
            rejoinText = ""
            rejoinPrompt = .passwordRequired
            return
        }
        Task { await room.rejoin() }
    }

    /// Another nickname, kept in the bookmark so the next join uses it too;
    /// a free one offered after a conflict.
    func askNick(_ room: RoomViewModel) {
        let nick = room.state.me.nick.isEmpty ? viewModel.owner.localpart ?? "" : room.state.me.nick
        rejoinText = room.state.joinFailure == .nickConflict ? RoomJoinError.suggestedNick(after: nick) : nick
        rejoinPrompt = .nickConflict
    }

    /// The room the destroy named: joined (bookmarked) and opened.
    func openAltRoom(_ room: RoomViewModel) {
        Task {
            guard let alt = await room.joinAltRoom() else { return }
            router.showScreen(.push) { _ in
                ChatScreen(viewModel: ChatViewModel(appEnv: env, owner: viewModel.owner, peer: alt, isRoom: true))
            }
        }
    }

    /// The members (the web's People button), whose Mention lands in the
    /// field here: in the wide window's info panel, else in the modal.
    func showMembers(_ room: RoomViewModel) {
        isInputFocused = false
        if isChatPaneRoot, let chatPane {
            chatPane.showMembers()
            return
        }
        router.showModal(size: .list) { [env] in
            RoomMembersScreen(room: room, env: env, onMention: mention)
        }
    }

    /// The forward window (ChatForwardPicker.swift) for `messages`: one chat
    /// picked opens with them over its composer, several get them at once.
    func showForward(_ messages: [TackyMessage]) {
        isInputFocused = false
        router.showModal(size: .list) { [viewModel] in
            ChatForwardPicker(
                owner: viewModel.owner,
                loadTargets: viewModel.forwardTargets,
                isEncrypted: ForwardTargets.carriesEncryption(messages) ? viewModel.forwardTargetEncrypted : nil
            ) { targets, comment in
                if targets.count == 1, let target = targets.first {
                    pendForward(messages, to: target)
                } else {
                    viewModel.forward(messages, to: targets.map(\.jid), comment: comment)
                }
            }
        }
    }

    /// The one chat picked opens, the forward waiting over its composer.
    func pendForward(_ messages: [TackyMessage], to target: ForwardTarget) {
        guard let peer = try? BareJID(chat: target.jid),
              let pending = ChatPendingForward(messages, sourceChat: viewModel.chatJID, author: forwardAuthor)
        else { return }
        let chat = ChatViewModel(appEnv: env, owner: viewModel.owner, peer: peer, isRoom: target.isRoom)
        chat.pendingForward = pending
        router.showChat(in: chatPane, chat)
    }

    /// Who wrote a message, as the forward's bar names them: a forward's
    /// own author, "You", a room's nick, the chat's title.
    func forwardAuthor(_ message: TackyMessage) -> String {
        if !message.forwardAuthor.isEmpty { return message.forwardAuthor }
        if message.isOutgoing { return String(localized: .chatMessageYou) }
        return viewModel.isGroupChat && !message.nick.isEmpty ? message.nick : viewModel.title
    }

    func mention(_ nick: String) {
        viewModel.mention(nick)
        isInputFocused = true
    }

    func showGroupCall() {
        guard let room = viewModel.room else { return }
        router.showScreen(.fullScreenCover) { _ in
            GroupCallScreen(room: room)
        }
    }

    func showMemberCard(_ nick: String) {
        guard let room = viewModel.room else { return }
        router.showModal {
            RoomMemberCard(room: room, nick: nick, onMention: { mention($0) })
        }
    }

    /// "Read by N people" of our message, from its menu's views line
    /// (`ChatMenuViews`): in a room each reader's card opens over it; a
    /// 1:1 chat's one row is the peer and when they read.
    func showReaders(_ readBy: ChatReadBy) {
        guard !readBy.isEmpty else { return }
        let room = viewModel.room
        let owner = viewModel.owner
        isInputFocused = false
        // After the menu is down, as Forward's window opens.
        Task { @MainActor in
            await Task.yield()
            router.showModal(size: .list) {
                ChatReadersPage(room: room, owner: owner, readBy: readBy, onMention: { mention($0) })
            }
        }
    }

    /// A 1:1 chat with an occupant whose real JID the room shows.
    func openPrivateChat(_ jid: BareJID) {
        router.showScreen(.push) { _ in
            ChatScreen(viewModel: ChatViewModel(appEnv: env, owner: viewModel.owner, peer: jid))
        }
    }

    /// Leaving is confirmed; the owner is told when the room would lose its last one (§3.2).
    func confirmLeave(_ room: RoomViewModel) {
        let lastOwner = RoomOwnership.isLastOwner(viewModel.owner.rawValue, members: room.state.members)
        router.showAlert(
            .alert,
            title: String(localized: "Rooms.leave", defaultValue: "Leave group"),
            subtitle: lastOwner
                ? String(localized: "Rooms.leave.lastOwner", defaultValue: "You’re the only owner. Name another first, or nobody can manage the group")
                : String(localized: "Rooms.leave.message", defaultValue: "Its history stays on this device")
        ) {
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
            Button(role: .destructive) {
                Task { await room.leave() }
            } label: {
                Text(String(localized: "Rooms.leave", defaultValue: "Leave group"))
            }
        }
    }

    /// C4: a delete is confirmed, and says how far it goes: for everyone (a
    /// retraction, our own rows only) or for us (`message delete`, any row,
    /// the others keep it). Several picked messages get the choices all of
    /// them allow, and the one chosen ends the selection.
    func confirmDelete(_ messages: [TackyMessage]) {
        let canRetract = !messages.isEmpty && messages.allSatisfy(viewModel.canRetract)
        let canDeleteForMe = !messages.isEmpty && messages.allSatisfy(viewModel.canDeleteForMe)
        let several = messages.count > 1
        router.showAlert(
            .confirmationDialog,
            title: String(localized: "Chat.message.actions.delete", defaultValue: "Delete"),
            subtitle: ChatSelectionActions.deleteSubtitle(several: several, canRetract: canRetract)
        ) {
            // For me first and plain, for everyone below it in red: a
            // mis-tap should not be the one that reaches everyone.
            if canDeleteForMe {
                Button {
                    viewModel.selection.clear()
                    viewModel.deleteForMe(messages)
                } label: {
                    Text(String(localized: "Chat.message.actions.deleteForMe", defaultValue: "Delete for Me"))
                }
            }
            if canRetract {
                Button(role: .destructive) {
                    viewModel.selection.clear()
                    messages.forEach(viewModel.retract)
                } label: {
                    Text(String(localized: "Chat.message.actions.deleteForEveryone", defaultValue: "Delete for Everyone"))
                }
            }
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
        }
    }

    /// A row OMEMO could not wrap goes out readable by the server only after a yes.
    func confirmSendUnencrypted(_ message: TackyMessage) {
        router.showAlert(
            .alert,
            title: String(localized: "Chat.message.plaintext.title", defaultValue: "Send Without Encryption?"),
            subtitle: String(localized: "Chat.message.plaintext.message", defaultValue: "The message will not be end-to-end encrypted. Servers on its way can read it")
        ) {
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
            Button(role: .destructive) {
                viewModel.sendUnencrypted(message)
            } label: {
                Text(String(localized: "Chat.message.plaintext.send", defaultValue: "Send Unencrypted"))
            }
        }
    }

    /// The stranger's gate's Report…, for one who wrote to us.
    var gateReport: (() -> Void)? {
        guard ReportRequest.offersAtGate(presenceGate, chat: viewModel.peer, account: viewModel.owner, messages: viewModel.messages) else { return nil }
        return { reportChat() }
    }

    /// Report… the person the chat is with, with what they last sent.
    func reportChat() {
        reportRequest = ReportTarget.person(
            viewModel.peer, name: viewModel.title, account: viewModel.owner, messages: viewModel.messages
        ).map(ReportRequest.report)
    }

    /// Report… a message's author (`ReportRequest.message`): in a group the
    /// occupant under the message's occupant id, not whoever holds its nick now.
    func report(_ message: TackyMessage) {
        let room = viewModel.room
        reportRequest = .message(
            message,
            chat: viewModel.peer,
            chatName: viewModel.title,
            account: viewModel.owner,
            isRoom: viewModel.isGroupChat,
            author: ReportRequest.author(of: message, occupants: room?.state.occupants ?? [:]) { room?.authors.realJID(forNick: $0) }
        )
    }

    /// NOTIFY.md §4: Block is confirmed.
    func confirmBlock() {
        router.showAlert(
            .alert,
            title: String(localized: "ChatsList.actions.block"),
            subtitle: String(localized: "ChatsList.block.message", defaultValue: "The server will refuse messages and calls from this contact")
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
