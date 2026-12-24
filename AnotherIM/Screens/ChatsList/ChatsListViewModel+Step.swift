import Foundation

// Ctrl+Tab and Ctrl+Shift+Tab step through the chats as listed (web's
// `state/keys.ts` stepChat, Telegram for macOS): the folder and the search
// in force narrowing what they reach, every account's rows in the list's
// order. The keys are the menu's (`MainCommands`); this is the arithmetic.

extension ChatsListViewModel {
    /// The rows as the list draws them, every account's in turn
    /// (`ChatsListScreen.chatsView`).
    var listedItems: [ChatListItem] {
        chats.keys.sorted().flatMap { chats[$0] ?? [] }
    }

    /// The row `delta` steps from the open chat, wrapping at both ends. With
    /// no chat open, or one the list does not show, forward lands on the
    /// first row and backward on the last; nothing when no row opens a chat.
    nonisolated static func step(
        _ rows: [ChatListItem],
        from current: (owner: BareJID, chat: String)?,
        by delta: Int
    ) -> ChatListItem? {
        let rows = rows.filter { $0.peer != nil }
        guard !rows.isEmpty else { return nil }
        let from = current.flatMap { current in
            rows.firstIndex { $0.owner == current.owner && RoomAddress.sameChat($0.entry.jid, current.chat) }
        }
        guard let from else { return delta >= 0 ? rows.first : rows.last }
        let count = rows.count
        return rows[((from + delta) % count + count) % count]
    }
}
