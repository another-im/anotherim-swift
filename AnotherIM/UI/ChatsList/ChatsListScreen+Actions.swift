import SwiftfulRouting
import SwiftUI

extension ChatsListScreen {
    func act(_ action: ChatListRowAction, on item: ChatListItem) {
        switch action {
        case .tap, .open: open(item)
        case .menu: break
        case .markRead: Task { await viewModel.markRead(item) }
        case .markUnread: Task { await viewModel.markUnread(item) }
        case .pin(let pinned): Task { await viewModel.setPinned(item, pinned: pinned) }
        case .mute(let choice): Task { await viewModel.mute(item, choice: choice) }
        case .unmute: Task { await viewModel.unmute(item) }
        case .notify(let choice): Task { await viewModel.setNotify(item, choice) }
        case .block: confirmBlock(item)
        case .unblock: Task { await viewModel.unblock(item) }
        case .close: close(item)
        case .acceptInvite: acceptInvite(item)
        case .declineInvite: declineInvite(item)
        case .acceptSecret: acceptSecret(item)
        case .declineSecret: secret(item) { try await $0.otrDecline(item.owner.rawValue, jid: item.entry.jid) }

        case .endSecret:
            router.confirmSecretEnd(name: item.displayName) { secret(item) { try await $0.otrEnd(item.owner.rawValue, jid: item.entry.jid) } }

        case .deleteSecret:
            router.confirmSecretDelete(keepsHistory: env.privacySettings.isOn(.preserveHistory)) {
                secret(item) { try await $0.otrForget(item.owner.rawValue, jid: item.entry.jid) }
            }
        }
    }

    /// opened before the group answers: its chat says a refusal
    private func acceptInvite(_ item: ChatListItem) {
        Task {
            do {
                try await viewModel.acceptRoomInvite(item)
                if let room = item.peer { openRoom(owner: item.owner, room: room) }
            } catch {
                router.showStatusToast(.warning(title: RoomJoinError.other(ErrorText.message(error)).message))
            }
        }
    }

    private func declineInvite(_ item: ChatListItem) {
        Task {
            do {
                try await viewModel.declineRoomInvite(item)
            } catch {
                router.showStatusToast(.warning(title: ErrorText.message(error)))
            }
        }
    }

    /// accepted, the chat opens: the conversation is what was asked for
    private func acceptSecret(_ item: ChatListItem) {
        secret(item) { api in
            try await api.otrAccept(item.owner.rawValue, jid: item.entry.jid)
            open(item)
        }
    }

    private func secret(_ item: ChatListItem, _ work: @escaping @MainActor (TackyAPI) async throws -> Void) {
        Task {
            do {
                try await work(env.api())
            } catch {
                router.showStatusToast(.warning(title: SecretWords.error(error)))
            }
        }
    }

    func folderMenu(_ id: String) -> [KitMenuEntry] {
        guard let folder = viewModel.folders.first(where: { $0.id == id }) else { return [] }
        return ChatFolderMenu.entries(of: folder, onSheet: { folderSheet = $0 }, onDelete: { deletedFolder = $0 })
    }

    private func open(_ item: ChatListItem) {
        if let chat = ChatViewModel(appEnv: env, owner: item.owner, privateChat: item.entry) {
            router.showChat(in: chatPane, chat)
            return
        }
        guard let peer = item.peer else { return }
        router.showChat(in: chatPane, owner: item.owner, peer: peer, ChatViewModel(
            appEnv: env,
            owner: item.owner,
            peer: peer,
            entry: item.entry,
            displayName: item.displayName
        ))
    }

    /// a found message: its chat, landed on the message
    func open(_ hit: ChatListMessageHit, entry: ChatEntry?, name: String, isRoom: Bool) {
        // a room's private message with no row in the list: its own, as one started from the room is
        let entry = entry ?? ChatEntry.privateMessage(jid: hit.chatJID)
        guard let peer = entry?.privateRoom ?? entry?.secretPeer ?? (try? BareJID(ChatEntry.stripJoin(hit.chatJID))) else { return }
        let chat = ChatViewModel(appEnv: env, owner: hit.owner, peer: peer, entry: entry, displayName: name, isRoom: isRoom)
        chat.landingTimestamp = hit.message.timestamp
        router.showChat(in: chatPane, chat)
    }

    /// a room with channels, from its one row or just made or joined: its page, where its channels are
    func openMuc2Room(owner: BareJID, room: String) {
        router.showScreen(.push) { [env] _ in
            Muc2RoomScreen(env: env, owner: owner, room: room)
        }
    }

    /// Add contact, its address filled in, for a stranger whose messages were dropped
    func addStranger(_ jid: BareJID, owner: BareJID) {
        let model = AddContactViewModel(appEnv: env)
        model.ownerCredentials = owner
        model.contactJID = jid.rawValue
        router.showScreen(.sheet) { [env, chatPane, router] _ in
            AddContactScreen(viewModel: model) { selfChat in
                router.showChat(in: chatPane, ChatViewModel(appEnv: env, owner: selfChat, peer: selfChat))
            }
        }
    }

    /// a room just made or joined: straight into its chat
    func openRoom(owner: BareJID, room: BareJID) {
        router.showChat(in: chatPane, owner: owner, peer: room, ChatViewModel(
            appEnv: env,
            owner: owner,
            peer: room,
            entry: viewModel.entry(owner: owner, jid: RoomAddress.chat(room.rawValue)),
            isRoom: true
        ))
    }

    /// web's `closeEntry`: a room we are in is left and closed once confirmed, anything else closes at once
    private func close(_ item: ChatListItem) {
        guard item.closeLeavesRoom else {
            Task { await viewModel.close(item) }
            return
        }
        let room = item.displayName
        router.showAlert(
            .alert,
            title: String(localized: "ChatsList.leaveAndClose.title", defaultValue: "Leave and close \(room)?"),
            subtitle: String(
                localized: "ChatsList.leaveAndClose.message",
                defaultValue: "You leave the group and the chat leaves your list. The history and the bookmark stay, so you can join again"
            )
        ) {
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
            Button(role: .destructive) {
                Task { await viewModel.leaveRoom(item) }
            } label: {
                Text(String(localized: "ChatsList.leaveAndClose.confirm", defaultValue: "Leave and close"))
            }
        }
    }

    private func confirmBlock(_ item: ChatListItem) {
        Task {
            var target: ReportTarget?
            if !item.entry.isPrivateInRoom, let jid = try? BareJID(item.entry.bareJID) {
                let open = chatPane?.chat.flatMap { $0.owner == item.owner && $0.peer == jid ? $0.messages : nil }
                target = await env.reportTarget(jid, name: item.displayName, account: item.owner, messages: open ?? [])
            }
            blockQuestion = BlockQuestion(kind: item.entry.isPrivateInRoom ? .privateChat : .contact, name: item.displayName, report: target) { [viewModel] in
                await viewModel.block(item)
            }
        }
    }

    // MARK: - Empty states

    var emptyChatsView: some View {
        KitEmptyState(
            title: String(localized: .chatsListEmptyTitle),
            systemImage: "bubble.left.and.bubble.right",
            message: String(localized: .chatsListEmptySubtitle)
        ) {
            Button(String(localized: .chatsListNewChat), action: onNewChat)
                .buttonStyle(.kitPrimary)
                .fixedSize()
        }
        .containerRelativeFrame([.horizontal, .vertical])
    }

    /// a folder with nothing in it now (Unread once all is read), with the way back to every chat
    var emptyFolderView: some View {
        emptyFolderState(viewModel.activeFolderID)
            .containerRelativeFrame([.horizontal, .vertical])
    }

    func emptyFolderState(_ folder: String) -> some View {
        let isUnread = folder == ChatListFolder.unreadID
        return KitEmptyState(
            title: isUnread
                ? String(localized: "ChatsList.folder.empty.unreadTitle", defaultValue: "All caught up")
                : String(localized: "ChatsList.folder.empty.title", defaultValue: "No chats here"),
            systemImage: isUnread ? "checkmark.message" : "tray",
            message: isUnread
                ? String(localized: "ChatsList.folder.empty.unreadSubtitle", defaultValue: "There are no unread messages")
                : String(localized: "ChatsList.folder.empty.subtitle", defaultValue: "No chat is in this folder right now")
        ) {
            Button(String(localized: "ChatsList.folder.showAll", defaultValue: "Show all chats")) {
                viewModel.selectFolder(ChatListFolder.allID)
            }
            .buttonStyle(.kitSecondary)
            .fixedSize()
        }
    }

    var errorView: some View {
        KitEmptyState(
            title: String(localized: .chatsListErrorTitle),
            systemImage: "exclamationmark.triangle",
            message: viewModel.loadError ?? String(localized: .chatsListErrorSubtitle)
        ) {
            Button(String(localized: .globalRetry)) {
                Task { await viewModel.refresh() }
            }
            .buttonStyle(.kitPrimary)
            .fixedSize()
        }
        .containerRelativeFrame([.horizontal, .vertical])
    }
}
