import SwiftUI

/// The chat header's menu: a group's (§5.4) or a contact's, the actions that open something given by the
/// screen.
struct ChatHeaderMenu: View {
    struct Actions {
        let showInfo: () -> Void
        let showMembers: (RoomViewModel) -> Void
        let showChannelNotify: () -> Void
        let showGroupCall: () -> Void
        let showEncryption: () -> Void
        let showScheduled: () -> Void
        let confirmClearHistory: () -> Void
        let confirmLeave: (RoomViewModel) -> Void
        let confirmBlock: () -> Void
        let report: () -> Void
    }

    @ObservedObject var viewModel: ChatViewModel
    /// Full history kept on this device (`preserveHistory`), which the timer's note says.
    let keepsHistory: Bool
    let hasChannelNotify: Bool
    let actions: Actions

    var body: some View {
        if let room = viewModel.room {
            roomMenu(room)
        } else {
            contactMenu
        }
    }

    @ViewBuilder
    private func roomMenu(_ room: RoomViewModel) -> some View {
        Button(String(localized: "Rooms.info.title", defaultValue: "Group info"), systemImage: "info.circle", action: actions.showInfo)
        Button(String(localized: "Rooms.members.title", defaultValue: "Members"), systemImage: "person.3") {
            actions.showMembers(room)
        }
        searchItem
        scheduledMessagesItem
        if hasChannelNotify {
            Button(String(localized: "Muc2.notify.menu", defaultValue: "Channel notifications…"), systemImage: "bell.badge", action: actions.showChannelNotify)
        }
        if room.state.call.joined {
            Button(String(localized: "Rooms.call.open", defaultValue: "Return to the call"), systemImage: "phone.arrow.up.right", action: actions.showGroupCall)
        }
        pinItem
        notifyMenu
        disappearingItem
        encryptionItem
        clearHistoryItem
        Divider()
        Button(String(localized: "Rooms.leave", defaultValue: "Leave group"), systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
            actions.confirmLeave(room)
        }
    }

    @ViewBuilder
    private var contactMenu: some View {
        Button(
            viewModel.isSelfChat
                ? String(localized: "Chat.header.account", defaultValue: "Account")
                : String(localized: .contactInfoTitle),
            systemImage: "person.crop.circle",
            action: actions.showInfo
        )
        searchItem
        scheduledMessagesItem
        pinItem

        if !viewModel.isSelfChat {
            notifyMenu
            disappearingItem
            if viewModel.supportsOMEMO {
                encryptionItem
            }
        }

        clearHistoryItem

        if !viewModel.isSelfChat {
            // not a domain's chat (a server's notices, a gateway): its block would take everyone on it
            if ReportTarget.isReportable(viewModel.peer, account: viewModel.owner) {
                Divider()
                Button(String(localized: "Report.action", defaultValue: "Report…"), systemImage: "exclamationmark.bubble", action: actions.report)
            }

            if viewModel.isBlocked {
                Button(String(localized: "ChatsList.actions.unblock", defaultValue: "Unblock contact"), systemImage: "hand.raised.slash") {
                    Task { await viewModel.unblock() }
                }
            } else {
                Button(String(localized: "ChatsList.actions.block"), systemImage: "hand.raised.fill", role: .destructive, action: actions.confirmBlock)
            }
        }
    }

    private var searchItem: some View {
        Button(String(localized: "Chat.search.menu", defaultValue: "Search"), systemImage: "magnifyingglass", action: viewModel.search.open)
    }

    private var pinItem: some View {
        Button(
            viewModel.isPinned
                ? String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin")
                : String(localized: "ChatsList.actions.pin", defaultValue: "Pin"),
            systemImage: viewModel.isPinned ? "pin.slash" : "pin"
        ) {
            Task { await viewModel.setPinned(!viewModel.isPinned) }
        }
    }

    private var notifyMenu: some View {
        NotifyLevelMenu(
            level: viewModel.notifyLevel, isRoom: viewModel.isGroupChat, until: viewModel.entry?.muteEnd,
            onPick: { choice in Task { await viewModel.setNotify(choice) } }
        )
    }

    private var encryptionItem: some View {
        Button(String(localized: .omemoSecurityTitle), systemImage: "key", action: actions.showEncryption)
    }

    /// a line of its own, not red: red is for what removes or blocks the contact (anotherim-js local-delete.ts)
    @ViewBuilder
    private var clearHistoryItem: some View {
        if viewModel.canClearHistory {
            Divider()
            Button(ClearHistory.menuTitle, systemImage: "eraser", action: actions.confirmClearHistory)
        }
    }

    /// The chat's scheduled messages, while it has any (ScheduledMessagesScreen.swift).
    @ViewBuilder
    private var scheduledMessagesItem: some View {
        if !viewModel.schedule.messages.isEmpty {
            Button(String(localized: "Chat.scheduled.menu", defaultValue: "Scheduled messages"), systemImage: "clock", action: actions.showScheduled)
        }
    }

    /// The chat's disappearing-messages timer, the one in force ticked: a contact's, or a room's we moderate.
    @ViewBuilder
    private var disappearingItem: some View {
        if viewModel.canSetDisappearing {
            let disappearing = viewModel.disappearing
            Menu {
                // a submenu shows no section headings: the note is a line of its own
                Text(disappearingNote)
                Picker(selection: Binding(get: { disappearing.seconds }, set: { value in
                    Task { await disappearing.set(value) }
                })) {
                    ForEach(disappearing.choices, id: \.self) { seconds in
                        Text(DisappearingWords.label(seconds)).tag(seconds)
                    }
                } label: {
                    EmptyView()
                }
                .pickerStyle(.inline)
            } label: {
                Text(String(localized: "Chat.disappearing.title", defaultValue: "Disappearing Messages"))
                Text(DisappearingWords.label(disappearing.seconds))
                Image(systemName: "timer")
            }
        }
    }

    /// What a timer does here: with full history on this device keeps a copy; only moderators see a room's,
    /// so it need not say so.
    private var disappearingNote: String {
        if keepsHistory {
            return String(localized: "Chat.disappearing.note.kept", defaultValue: "Messages vanish this long after sending. A copy stays here.")
        }
        return viewModel.room != nil
            ? String(localized: "Chat.disappearing.note.room", defaultValue: "Messages vanish for every member this long after sending.")
            : String(localized: "Chat.disappearing.note", defaultValue: "Messages vanish on both sides this long after sending.")
    }
}
