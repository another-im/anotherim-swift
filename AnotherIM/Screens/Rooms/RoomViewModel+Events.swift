import Foundation

// MARK: - The events a room's model takes
extension RoomViewModel {
    /// The kinds `handle` acts on, picked on the runtime: this room's, the
    /// group calls and the connection. A catch-up's traffic of every other
    /// chat never wakes the room's screens.
    nonisolated static func wants(_ event: XMPPEvent, owner: BareJID, room: String) -> Bool {
        guard event.account == owner else { return false }
        switch event.kind {
        case .room(let roomEvent):
            return roomEvent.room == room

        case .groupCall, .connectionState:
            return true

        case .chatListItem(let row):
            return RoomAddress.sameChat(row.jid, RoomAddress.chat(room))

        case .chatListRemove(let jid):
            return RoomAddress.sameChat(jid, RoomAddress.chat(room))

        case .messageChatState(let jid, _, _), .authorChanged(let jid, _):
            return RoomAddress.room(jid) == room

        case .captchaChallenge(let challenge):
            return RoomAddress.room(challenge.from) == room

        default:
            return false
        }
    }

    /// A notice's line for the toast.
    static func text(of notice: RoomNotice.Kind) -> String {
        switch notice {
        case .declined(let from, let reason):
            let who = from.split(separator: "@").first.map(String.init) ?? from
            let base = String(localized: "Rooms.notice.declined", defaultValue: "\(who) declined the invitation.")
            return reason.isEmpty ? base : "\(base) \(reason)"

        case .subjectChanged(let nick):
            return String(localized: "Rooms.notice.subject", defaultValue: "\(nick) changed the topic.")

        case .callFailed(let reason):
            return String(localized: "Rooms.notice.callFailed", defaultValue: "The call could not start: \(reason)")

        case .callWarning(let reason):
            return reason

        case .refused(let text):
            return RoomJoinError(text).message

        case .inviteRefused(let to, let why):
            return String(localized: "Rooms.notice.inviteRefused", defaultValue: "Could not invite \(to): \(why)")
        }
    }
}
