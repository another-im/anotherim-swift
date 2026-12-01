import Foundation

// Closing a chat (web's `state/chat-actions.ts` close / closeEntry): the
// user closes it -- the server never does -- by the row's swipe or its
// menu, and it comes back with its next message or when opened again.

extension ChatListItem {
    /// Whether the row has a close (web's `closeEntry`): never the self chat,
    /// the one row every account keeps, nor a chat already closed.
    var isClosable: Bool {
        !isSelfChat && !entry.closed
    }

    /// Its close leaves the room first, and asks (web's `inRoom`): a room
    /// joined, joining or set to join.
    var closeLeavesRoom: Bool {
        entry.isRoom && (entry.autojoin || ["joined", "joining"].contains(entry.roomState))
    }
}

extension ChatsListViewModel {
    /// Whether the list draws a row: a listed one, and while searching also
    /// one the user closed (web's `contacts`), which opened is a conversation again.
    nonisolated static func isShown(_ entry: ChatEntry, draft: String = "", searching: Bool) -> Bool {
        isListed(entry, draft: draft) || (searching && entry.closed && !entry.jid.isEmpty)
    }

    /// The row with `closed` set, as the backend's `chatlist Item` will bring it.
    nonisolated static func closedRow(_ entry: ChatEntry) -> ChatEntry {
        var fields = entry.raw.objectValue
        fields["closed"] = true
        return ChatEntry(.object(fields))
    }
}
