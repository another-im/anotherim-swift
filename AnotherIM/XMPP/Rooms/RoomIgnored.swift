import Foundation

/// Who of a room this account blocks or has hidden there: set apart under Ignored and not counted (anotherim-js
/// state/muc-room.ts `occupantIgnored`).
struct RoomIgnored: Equatable, Sendable {
    var room = ""
    /// the block list's entries (`BlockedEntry.folded`): a real address, or `room/nick`
    var blocked: Set<String> = []
    /// the room's hide keys (`ChatHiddenSenders`)
    var hidden: Set<String> = []

    var isEmpty: Bool { blocked.isEmpty && hidden.isEmpty }

    /// `jid`: the real address, bare and in lowercase; "" where the room hides it.
    func contains(jid: String, nick: String, occupantID: String) -> Bool {
        if !jid.isEmpty, blocked.contains(jid) { return true }
        if !nick.isEmpty, blocked.contains("\(room)/\(nick)") { return true }
        return ChatHiddenSenders.hidden(hidden, room: room, sender: .init(occupantID: occupantID, jid: jid, nick: nick))
    }
}
