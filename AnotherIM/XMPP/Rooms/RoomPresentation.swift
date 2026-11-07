import Foundation

/// What the chat list makes of a chat's row (GROUPCHATS-SPEC.md §5.1).
enum RoomPresentation {
    /// Whether the chat list draws a row (web's `state/chat-actions.ts`
    /// isListed, CHATLIST.md §2): never one the user closed; otherwise a
    /// conversation -- history either way, a draft, Saved messages, and for a
    /// room a join (or one on the way), autojoin or an invite waiting. A
    /// roster contact never written to, or a bookmark with none of those, is
    /// the address book's (New Chat), not a conversation.
    static func isListed(_ entry: ChatEntry) -> Bool {
        guard !entry.jid.isEmpty, !entry.closed else { return false }
        if entry.lastActivity > 0 || entry.lastMessage != nil || entry.selfChat { return true }
        if !entry.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        guard entry.isRoom else { return false }
        return entry.autojoin || entry.invited || ["joined", "joining"].contains(entry.roomState)
    }
}
