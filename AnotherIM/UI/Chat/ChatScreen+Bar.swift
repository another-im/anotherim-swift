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
                Menu {
                    Button(String(localized: .contactInfoActionAudioCall), systemImage: "phone") { viewModel.startCall(video: false) }
                    Button(String(localized: .contactInfoActionVideoCall), systemImage: "video") { viewModel.startCall(video: true) }
                } label: {
                    KitBarGlyph(systemImage: "phone")
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Chat.call", defaultValue: "Call"))
                .accessibilityIdentifier("chat.header.call")
            }
            if isWideWindow {
                KitBarButton(systemImage: "sidebar.right", label: String(localized: "Chat.info.toggle", defaultValue: "Info"), isOn: isInfoPanelOpen) {
                    showConversationInfo()
                }
                .accessibilityIdentifier("chat.header.infoPanel")
            }
            Menu {
                if let room = viewModel.room {
                    roomMenu(room)
                } else {
                    contactMenu
                }
            } label: {
                KitBarGlyph(systemImage: "ellipsis")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Chat.menu", defaultValue: "More"))
            .accessibilityIdentifier("chat.header.menu")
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
            onDeclineRequest: { confirmingDecline = true }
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
        .contextMenu { encryptionChoice }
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

    /// the padlock's long press: the encryption in force ticked, off only once confirmed
    @ViewBuilder
    var encryptionChoice: some View {
        if let enabled = viewModel.encryptionSwitch {
            Button {
                if !enabled { viewModel.toggleEncryption() }
            } label: {
                Label(String(localized: "Chat.lock.omemo", defaultValue: "Encrypted (OMEMO)"), systemImage: enabled ? "checkmark" : "lock")
            }
            Button {
                if enabled { confirmingEncryptionOff = true }
            } label: {
                Label(String(localized: "Chat.lock.none", defaultValue: "Not encrypted"), systemImage: enabled ? "lock.open" : "checkmark")
            }
        }
        Button(String(localized: .omemoSecurityTitle), systemImage: "key", action: showEncryptionDetails)
    }

    @ViewBuilder
    func roomMenu(_ room: RoomViewModel) -> some View {
        Button(String(localized: "Rooms.info.title", defaultValue: "Group info"), systemImage: "info.circle", action: showConversationInfo)
        Button(String(localized: "Rooms.members.title", defaultValue: "Members"), systemImage: "person.3") {
            showMembers(room)
        }
        searchItem
        scheduledMessagesItem
        if room.state.call.joined {
            Button(String(localized: "Rooms.call.open", defaultValue: "Return to the call"), systemImage: "phone.arrow.up.right", action: showGroupCall)
        }
        chatPinItem
        notifyItem
        disappearingItem
        Button(String(localized: .omemoSecurityTitle), systemImage: "key", action: showEncryptionDetails)
        clearHistoryItem
        Divider()
        Button(String(localized: "Rooms.leave", defaultValue: "Leave group"), systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
            confirmLeave(room)
        }
    }

    /// Notifications and its levels (style guide 4в25)
    var notifyItem: some View {
        KitSystemMenu(entries: ChatNotifyMenu.entries(
            level: viewModel.notifyLevel,
            isRoom: viewModel.isGroupChat,
            end: viewModel.entry?.muteEnd,
            onChoose: { choice in Task { await viewModel.setNotify(choice) } }
        ))
    }

    @ViewBuilder
    var contactMenu: some View {
        Button(
            viewModel.isSelfChat ? String(localized: "Chat.header.account", defaultValue: "Account") : String(localized: .contactInfoTitle),
            systemImage: "person.crop.circle",
            action: showConversationInfo
        )
        searchItem
        scheduledMessagesItem
        chatPinItem
        if !viewModel.isSelfChat {
            notifyItem
            disappearingItem
            if viewModel.supportsOMEMO {
                Button(String(localized: .omemoSecurityTitle), systemImage: "key", action: showEncryptionDetails)
            }
        }
        clearHistoryItem
        if !viewModel.isSelfChat {
            // not a domain's chat: its block would take everyone on it
            if ReportTarget.isReportable(viewModel.peer, account: viewModel.owner) {
                Divider()
                Button(String(localized: "Report.action", defaultValue: "Report…"), systemImage: "exclamationmark.bubble", action: reportChat)
            }
            if viewModel.isBlocked {
                Button(String(localized: "ChatsList.actions.unblock", defaultValue: "Unblock contact"), systemImage: "hand.raised.slash") {
                    Task { await viewModel.unblock() }
                }
            } else {
                Button(String(localized: "ChatsList.actions.block"), systemImage: "hand.raised.fill", role: .destructive, action: confirmBlock)
            }
        }
    }

    @ViewBuilder
    var disappearingItem: some View {
        if viewModel.canSetDisappearing {
            ChatDisappearingMenu(disappearing: viewModel.disappearing, isRoom: viewModel.room != nil, keepsHistory: viewModel.keepsClearedHistory)
        }
    }

    var searchItem: some View {
        Button(String(localized: "Chat.search.menu", defaultValue: "Search"), systemImage: "magnifyingglass", action: viewModel.search.open)
    }

    /// the chat's own pin in the chat list, not a message's
    var chatPinItem: some View {
        Button(
            viewModel.isPinned
                ? String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin")
                : String(localized: "ChatsList.actions.pin", defaultValue: "Pin"),
            systemImage: viewModel.isPinned ? "pin.slash" : "pin"
        ) {
            Task { await viewModel.setPinned(!viewModel.isPinned) }
        }
    }

    @ViewBuilder
    var scheduledMessagesItem: some View {
        if !viewModel.schedule.messages.isEmpty {
            Button(String(localized: "Chat.scheduled.menu", defaultValue: "Scheduled messages"), systemImage: "clock", action: showScheduledMessages)
        }
    }
}
