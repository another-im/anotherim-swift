import SwiftUI

/// The chat's bar: back (or selection's cross), the identity, the tools, the menu, and the strips under it.
extension ChatScreen {
    var isSelecting: Bool {
        viewModel.selection.isActive
    }

    /// the wide window's info panel is open beside this chat: its switch wears the accent
    var isInfoPanelOpen: Bool {
        isChatPaneRoot && chatPane?.isInfoOpen == true
    }

    /// Back, none at the root of the wide window's pane; in selection mode the cross that ends it, at the
    /// leading edge (style guide 4в12).
    var isSearching: Bool {
        viewModel.search.isOpen && !isSelecting
    }

    @ViewBuilder
    var barLeading: some View {
        if isSearching {
            EmptyView()
        } else if isSelecting {
            KitBarButton(systemImage: "xmark", label: String(localized: "Chat.selection.clear", defaultValue: "Clear selection")) {
                viewModel.selection.clear()
            }
            .accessibilityIdentifier("chat.selection.clear")
        } else if !isChatPaneRoot {
            KitBackButton { router.dismissScreen() }
        }
    }

    @ViewBuilder
    var barTitle: some View {
        if isSearching {
            ChatSearchField(search: viewModel.search)
        } else if isSelecting {
            KitBarTitle(title: String(localized: "Chat.selection.count", defaultValue: "\(viewModel.selection.count) selected"))
        } else {
            ChatHeaderIdentity(
                name: viewModel.title,
                line: headerLine,
                infoLabel: viewModel.room != nil
                    ? String(localized: "Rooms.info.title", defaultValue: "Group info")
                    : String(localized: .contactInfoTitle),
                action: showConversationInfo
            ) {
                KitAvatar(
                    avatars: env.avatars,
                    jid: viewModel.peer,
                    account: viewModel.owner,
                    size: .small,
                    name: viewModel.isSelfChat ? nil : viewModel.title,
                    isRoom: viewModel.isGroupChat
                )
            }
        }
    }

    var headerLine: ChatHeaderLine {
        var line: ChatHeaderLine
        if let room = viewModel.room {
            line = .room(subtitle: room.subtitle, typists: room.state.typingNicks(now: room.now))
        } else {
            let presence = viewModel.peerPresence
            line = .contact(presence: presence.line, isTyping: presence.isTyping, isBlocked: viewModel.isBlocked)
            // a name nobody vouched for goes with its address (style guide 4в16)
            line.address = viewModel.entry?.strangerAddress
        }
        if viewModel.disappearing.isSupported {
            line.timer = viewModel.disappearing.seconds
        }
        return line
    }

    /// The padlock (a tap the keys, a long press or a right click the encryption), a group's people and call,
    /// a 1:1 call with its menu of audio or video, the wide window's info switch, and the menu.
    var barTrailing: some View {
        HStack(spacing: 0) {
            if let padlock {
                padlockButton(padlock)
            }
            if let room = viewModel.room {
                KitBarButton(systemImage: "person.2", label: String(localized: "Rooms.members.title", defaultValue: "Members")) {
                    showMembers(room)
                }
            }
            if let room = viewModel.room, room.isOnline, room.state.me.isPresent, !room.state.call.joined {
                KitBarButton(systemImage: "phone", label: String(localized: "Rooms.call.start", defaultValue: "Group call")) {
                    Task {
                        let started = room.state.call.active ? await room.joinCall(video: false) : await room.startCall(video: false)
                        if started { showGroupCall() }
                    }
                }
            }
            if viewModel.canCall {
                KitMenuButton(entries: { callEntries }, identifier: "chat.header.call", label: {
                    KitBarGlyph(systemImage: "phone")
                })
                .accessibilityLabel(String(localized: "Chat.call", defaultValue: "Call"))
            }
            if isWideWindow {
                KitBarButton(systemImage: "sidebar.right", label: String(localized: "Chat.info.toggle", defaultValue: "Info"), isOn: isInfoPanelOpen) {
                    showConversationInfo()
                }
                .accessibilityIdentifier("chat.header.infoPanel")
            }
            KitMenuButton(entries: { viewModel.room.map(roomMenu) ?? contactMenu }, identifier: "chat.header.menu", label: {
                KitBarGlyph(systemImage: "ellipsis")
            })
            .accessibilityLabel(String(localized: "Chat.menu", defaultValue: "More"))
        }
    }

    var barStrips: some View {
        ChatStrips(
            security: viewModel.securityState,
            roomBanner: viewModel.room?.banner,
            room: viewModel.room,
            pins: viewModel.pins,
            pinnedRows: viewModel.pinnedRows,
            onShowEncryption: showEncryptionDetails,
            onShowInfo: showConversationInfo,
            onRejoin: rejoin,
            onJoinCall: { room in
                Task { if await room.joinCall(video: false) { showGroupCall() } }
            },
            onGotoPin: { viewModel.goto(timestamp: $0) },
            request: viewModel.contactRequest,
            chatName: viewModel.title,
            headerAddress: viewModel.entry?.strangerAddress,
            onDeclineRequest: {
                // a gateway the account's server lists is not reported
                if viewModel.contactRequest.gateway != nil {
                    Task { await viewModel.contactRequest.decline() }
                } else {
                    confirmingDecline = true
                }
            }
        )
    }
}

// MARK: - Padlock and menus

extension ChatScreen {
    var padlock: ChatHeaderPadlock? {
        viewModel.room != nil
            ? ChatHeaderPadlock(roomSwitch: viewModel.encryptionSwitch)
            : ChatHeaderPadlock(security: viewModel.securityState)
    }

    func padlockButton(_ padlock: ChatHeaderPadlock) -> some View {
        KitBarButton(
            systemImage: padlock.systemImage,
            label: padlock.label,
            tint: padlock.tint ?? SharedStyle.Colors.Elements.active,
            action: showEncryptionDetails
        )
        .kitHoldMenu { encryptionChoice }
        .accessibilityHint(String(localized: "Chat.lock.hint", defaultValue: "Opens the OMEMO keys; hold to choose the encryption"))
        .accessibilityIdentifier("chat.header.lock")
        .confirmationDialog(
            String(localized: "Chat.lock.off.title", defaultValue: "Disable encryption?"),
            isPresented: $confirmingEncryptionOff,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Chat.lock.off.confirm", defaultValue: "Disable encryption"), role: .destructive) {
                if viewModel.encryptionSwitch == true { viewModel.toggleEncryption() }
            }
        } message: {
            Text(String(
                localized: "Chat.lock.off.message",
                defaultValue: "Messages here will be sent without end-to-end encryption, readable by the servers they pass through. You can turn encryption back on from the padlock at any time"
            ))
        }
    }

    var callEntries: [KitMenuEntry] {
        [
            .item(KitMenuItem(id: "call.audio", title: String(localized: .contactInfoActionAudioCall), systemImage: "phone") { viewModel.startCall(video: false) }),
            .item(KitMenuItem(id: "call.video", title: String(localized: .contactInfoActionVideoCall), systemImage: "video") { viewModel.startCall(video: true) })
        ]
    }

    /// the padlock's long press: the encryption in force ticked, off only once confirmed
    var encryptionChoice: [KitMenuEntry] {
        var entries: [KitMenuEntry] = []
        if let enabled = viewModel.encryptionSwitch {
            entries.append(.item(KitMenuItem(id: "lock.omemo", title: String(localized: "Chat.lock.omemo", defaultValue: "Encrypted (OMEMO)"), systemImage: "lock", isChecked: enabled) {
                if !enabled { viewModel.toggleEncryption() }
            }))
            entries.append(.item(KitMenuItem(id: "lock.none", title: String(localized: "Chat.lock.none", defaultValue: "Not encrypted"), systemImage: "lock.open", isChecked: !enabled) {
                if enabled { confirmingEncryptionOff = true }
            }))
        }
        entries.append(keysItem)
        return entries
    }

    var keysItem: KitMenuEntry {
        .item(KitMenuItem(id: "keys", title: String(localized: .omemoSecurityTitle), systemImage: "key", action: showEncryptionDetails))
    }

    func roomMenu(_ room: RoomViewModel) -> [KitMenuEntry] {
        var entries: [KitMenuEntry] = [
            .item(KitMenuItem(id: "info", title: String(localized: "Rooms.info.title", defaultValue: "Group info"), systemImage: "info.circle", action: showConversationInfo)),
            .item(KitMenuItem(id: "members", title: String(localized: "Rooms.members.title", defaultValue: "Members"), systemImage: "person.3") {
                showMembers(room)
            }),
            searchItem
        ]
        entries += scheduledMessagesItem
        if room.state.call.joined {
            entries.append(.item(KitMenuItem(id: "call.open", title: String(localized: "Rooms.call.open", defaultValue: "Return to the call"), systemImage: "phone.arrow.up.right", action: showGroupCall)))
        }
        entries.append(chatPinItem)
        entries += channelNotifyItem
        entries += notifyItem
        entries += disappearingItem
        entries.append(keysItem)
        entries += clearHistoryItem
        entries.append(.separator("leave"))
        entries.append(.item(KitMenuItem(id: "leave", title: String(localized: "Rooms.leave", defaultValue: "Leave group"), systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
            confirmLeave(room)
        }))
        return entries
    }

    /// a channel's own levels in its room (the room's rules or our choice), before the chat's Notifications
    var channelNotifyItem: [KitMenuEntry] {
        guard let room = channelNotifyRoom else { return [] }
        return [.item(KitMenuItem(id: "notify.channel", title: String(localized: "Muc2.notify.menu", defaultValue: "Channel notifications…"), systemImage: "bell.badge") {
            showChannelNotify(room: room)
        })]
    }

    /// The room of a channel whose notifications we choose: a text or voice channel of a room we are a
    /// member of, with no requirements (its client subscribes those whole, and the room's rules skip them).
    var channelNotifyRoom: String? {
        guard let entry = viewModel.entry, !entry.muc2Room.isEmpty, ["text", "voice", ""].contains(entry.muc2Kind),
              entry.requires.isEmpty
        else { return nil }
        let room = RoomAddress.room(entry.muc2Room).lowercased()
        guard env.muc2.isMember(viewModel.owner, room) else { return nil }
        if let channel = env.muc2.channel(viewModel.owner, room: room, jid: viewModel.chatJID), !(channel.requires ?? []).isEmpty {
            return nil
        }
        return room
    }

    func showChannelNotify(room: String) {
        let owner = viewModel.owner
        let channel = RoomAddress.room(viewModel.chatJID)
        let name = viewModel.title
        let keepsDefaults = env.muc2.room(owner, room)?.features?.contains(Muc2Abilities.defaultsFeature) == true
        router.showScreen(.sheet) { [env] _ in
            Muc2ChannelNotifySheet(
                model: Muc2ChannelNotifyModel(owner: owner, room: room, channel: channel, api: { try? env.api() }),
                channelName: name,
                roomHasDefaults: keepsDefaults
            )
        }
    }

    /// Notifications and its levels (style guide 4в25)
    var notifyItem: [KitMenuEntry] {
        ChatNotifyMenu.entries(
            level: viewModel.notifyLevel,
            isRoom: viewModel.isGroupChat,
            end: viewModel.entry?.muteEnd,
            onChoose: { choice in Task { await viewModel.setNotify(choice) } }
        )
    }

    var contactMenu: [KitMenuEntry] {
        var entries: [KitMenuEntry] = [
            .item(KitMenuItem(
                id: "info",
                title: viewModel.isSelfChat ? String(localized: "Chat.header.account", defaultValue: "Account") : String(localized: .contactInfoTitle),
                systemImage: "person.crop.circle",
                action: showConversationInfo
            )),
            searchItem
        ]
        entries += scheduledMessagesItem
        entries.append(chatPinItem)
        if !viewModel.isSelfChat {
            entries += notifyItem
            entries += disappearingItem
            if viewModel.supportsOMEMO {
                entries.append(keysItem)
            }
        }
        entries += clearHistoryItem
        if !viewModel.isSelfChat {
            // not a domain's chat: its block would take everyone on it
            if ReportTarget.isReportable(viewModel.peer, account: viewModel.owner) {
                entries.append(.separator("report"))
                entries.append(.item(KitMenuItem(id: "report", title: String(localized: "Report.action", defaultValue: "Report…"), systemImage: "exclamationmark.bubble", action: reportChat)))
            }
            if viewModel.isBlocked {
                entries.append(.item(KitMenuItem(id: "unblock", title: String(localized: "ChatsList.actions.unblock", defaultValue: "Unblock contact"), systemImage: "hand.raised.slash") {
                    Task { await viewModel.unblock() }
                }))
            } else {
                entries.append(.item(KitMenuItem(id: "block", title: String(localized: "ChatsList.actions.block"), systemImage: "hand.raised.fill", role: .destructive, action: confirmBlock)))
            }
        }
        return entries
    }

    var disappearingItem: [KitMenuEntry] {
        guard viewModel.canSetDisappearing else { return [] }
        return [ChatDisappearingMenu.entry(disappearing: viewModel.disappearing, isRoom: viewModel.room != nil, keepsHistory: viewModel.keepsClearedHistory)]
    }

    var searchItem: KitMenuEntry {
        .item(KitMenuItem(id: "search", title: String(localized: "Chat.search.menu", defaultValue: "Search"), systemImage: "magnifyingglass", action: viewModel.search.open))
    }

    /// the chat's own pin in the chat list, not a message's
    var chatPinItem: KitMenuEntry {
        .item(KitMenuItem(
            id: "pin",
            title: viewModel.isPinned
                ? String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin")
                : String(localized: "ChatsList.actions.pin", defaultValue: "Pin"),
            systemImage: viewModel.isPinned ? "pin.slash" : "pin"
        ) {
            Task { await viewModel.setPinned(!viewModel.isPinned) }
        })
    }

    var scheduledMessagesItem: [KitMenuEntry] {
        guard !viewModel.schedule.messages.isEmpty else { return [] }
        return [.item(KitMenuItem(id: "scheduled", title: String(localized: "Chat.scheduled.menu", defaultValue: "Scheduled messages"), systemImage: "clock", action: showScheduledMessages))]
    }
}
