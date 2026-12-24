import SwiftUI

extension ChatListItem {
    /// moves the read point to the newest message, or takes a mark away
    var canMarkRead: Bool {
        (entry.unread > 0 && entry.lastMessage != nil) || entry.markedUnread
    }

    var canMarkUnread: Bool {
        entry.unread == 0 && !entry.markedUnread && !isSelfChat
    }
}

/// The row's acts, one list for its menu, its swipes and VoiceOver.
extension ChatListRow {
    /// the menu on a held row (or a right click): open, read state, pin, mute, block, close
    var menuEntries: [KitMenuEntry] {
        if entry.isAskingSecret { return askingItems.map { .item($0) } }
        var entries: [KitMenuEntry] = [
            .item(KitMenuItem(id: "open", title: String(localized: .chatsListActionsSendMessage), systemImage: "message") { onAction(.open) })
        ]
        if item.canMarkRead {
            entries.append(.item(KitMenuItem(id: "read", title: markReadTitle, systemImage: "checkmark.message") { onAction(.markRead) }))
        }
        if item.canMarkUnread {
            entries.append(.item(KitMenuItem(id: "unread", title: markUnreadTitle, systemImage: "message.badge") { onAction(.markUnread) }))
        }
        let pinned = entry.pinned > 0
        entries.append(.item(KitMenuItem(id: "pin", title: pinTitle, systemImage: pinned ? "pin.slash" : "pin") { onAction(.pin(!pinned)) }))
        if !item.isSelfChat {
            entries += ChatNotifyMenu.entries(
                level: ChatNotifyLevel(entry: entry),
                isRoom: entry.isRoom,
                end: entry.muteEnd,
                onChoose: { onAction(.notify($0)) }
            )
        }
        if entry.isSecret { return entries + secretItems }
        // a room's leave is its close, below
        if model.canBlock, !entry.isRoom, !item.isSelfChat {
            if model.isBlocked {
                entries.append(.item(KitMenuItem(
                    id: "unblock",
                    title: BlockQuestion.unblock,
                    systemImage: "hand.raised.slash"
                ) { onAction(.unblock) }))
            } else {
                entries.append(.item(KitMenuItem(
                    id: "block",
                    title: BlockQuestion.action,
                    systemImage: "hand.raised.fill",
                    role: .destructive
                ) { onAction(.block) }))
            }
        }
        if item.isClosable {
            entries.append(.item(KitMenuItem(
                id: "close",
                title: closeTitle,
                systemImage: item.closeLeavesRoom ? "rectangle.portrait.and.arrow.right" : "xmark",
                role: item.closeLeavesRoom ? .destructive : .normal
            ) { onAction(.close) }))
        }
        return entries
    }

    private var askingItems: [KitMenuItem] {
        [
            KitMenuItem(id: "accept", title: SecretWords.accept, systemImage: "checkmark") { onAction(.acceptSecret) },
            KitMenuItem(id: "decline", title: SecretWords.decline, systemImage: "xmark", role: .destructive) { onAction(.declineSecret) }
        ]
    }

    /// a secret chat is deleted where another is closed: closed, it would go on out of sight
    private var secretItems: [KitMenuEntry] {
        var entries: [KitMenuEntry] = [.separator("secret")]
        if entry.isLiveSecret {
            entries.append(.item(KitMenuItem(id: "secret.end", title: SecretWords.end, systemImage: "lock.open") { onAction(.endSecret) }))
        }
        entries.append(.item(KitMenuItem(id: "secret.delete", title: SecretWords.delete, systemImage: "trash", role: .destructive) { onAction(.deleteSecret) }))
        return entries
    }

    /// the acts VoiceOver offers on the row, as its swipes and menu have them
    var accessibilityItems: [KitMenuItem] {
        if entry.isAskingSecret { return askingItems }
        var items: [KitMenuItem] = []
        if item.canMarkRead {
            items.append(KitMenuItem(id: "read", title: markReadTitle) { onAction(.markRead) })
        }
        if item.canMarkUnread {
            items.append(KitMenuItem(id: "unread", title: markUnreadTitle) { onAction(.markUnread) })
        }
        let pinned = entry.pinned > 0
        items.append(KitMenuItem(id: "pin", title: pinTitle) { onAction(.pin(!pinned)) })
        if entry.isSecret {
            items.append(KitMenuItem(id: "secret.delete", title: SecretWords.delete) { onAction(.deleteSecret) })
        } else if item.isClosable {
            items.append(KitMenuItem(id: "close", title: closeTitle) { onAction(.close) })
        }
        return items
    }

    /// dragged to the right: Read while anything is unread, else Unread, then Pin
    var leadingActions: [KitSwipeAction] {
        var actions: [KitSwipeAction] = []
        if item.canMarkRead {
            actions.append(KitSwipeAction(
                id: "read",
                title: String(localized: "ChatsList.swipe.read", defaultValue: "Read"),
                systemImage: "checkmark.message.fill",
                tint: SharedStyle.Colors.Elements.active
            ) { onAction(.markRead) })
        } else if item.canMarkUnread {
            actions.append(KitSwipeAction(
                id: "unread",
                title: String(localized: "ChatsList.swipe.unread", defaultValue: "Unread"),
                systemImage: "message.badge.fill",
                tint: SharedStyle.Colors.Elements.active
            ) { onAction(.markUnread) })
        }
        let pinned = entry.pinned > 0
        actions.append(KitSwipeAction(
            id: "pin",
            title: pinTitle,
            systemImage: pinned ? "pin.slash.fill" : "pin.fill",
            tint: SharedStyle.Colors.Status.orange
        ) { onAction(.pin(!pinned)) })
        return actions
    }

    /// dragged to the left: Close (or Leave, and a secret chat's Delete, which ask first), then Mute with its spans, or Unmute
    var trailingActions: [KitSwipeAction] {
        var actions: [KitSwipeAction] = []
        if entry.isSecret {
            actions.append(KitSwipeAction(
                id: "delete",
                title: String(localized: "SecretChat.swipe.delete", defaultValue: "Delete"),
                systemImage: "trash.fill",
                tint: SharedStyle.Colors.Status.red
            ) { onAction(.deleteSecret) })
        } else if item.isClosable {
            actions.append(KitSwipeAction(
                id: "close",
                title: item.closeLeavesRoom
                    ? String(localized: "ChatsList.swipe.leave", defaultValue: "Leave")
                    : String(localized: "ChatsList.swipe.close", defaultValue: "Close"),
                systemImage: item.closeLeavesRoom ? "rectangle.portrait.and.arrow.right" : "xmark",
                tint: SharedStyle.Colors.Status.red,
                removesRow: !item.closeLeavesRoom
            ) { onAction(.close) })
        }
        if !item.isSelfChat {
            if isSilenced {
                actions.append(KitSwipeAction(
                    id: "mute",
                    title: String(localized: "Chat.mute.unmute", defaultValue: "Unmute"),
                    systemImage: "bell.fill",
                    tint: SharedStyle.Colors.Elements.inactive
                ) { onAction(.unmute) })
            } else {
                actions.append(KitSwipeAction(
                    id: "mute",
                    title: String(localized: "Chat.mute.title", defaultValue: "Mute"),
                    systemImage: "bell.slash.fill",
                    tint: SharedStyle.Colors.Elements.inactive,
                    choices: MuteChoice.all.map { choice in
                        KitSwipeAction.Choice(id: choice.id, title: choice.title) { onAction(.mute(choice)) }
                    }
                ))
            }
        }
        return actions
    }

    private var markReadTitle: String {
        String(localized: "ChatsList.actions.markRead", defaultValue: "Mark as read")
    }

    private var markUnreadTitle: String {
        String(localized: "ChatsList.actions.markUnread", defaultValue: "Mark as unread")
    }

    private var pinTitle: String {
        entry.pinned > 0
            ? String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin")
            : String(localized: "ChatsList.actions.pin", defaultValue: "Pin")
    }

    /// "Leave and close…" for a room we are in, "Close chat" for anything else
    private var closeTitle: String {
        item.closeLeavesRoom
            ? String(localized: "ChatsList.actions.leaveAndClose", defaultValue: "Leave and close…")
            : String(localized: "ChatsList.actions.close", defaultValue: "Close chat")
    }
}
