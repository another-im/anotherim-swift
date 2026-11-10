import Foundation

/// The rooms that are no more, for the session (anotherim-js
/// state/destroyed-rooms.ts): destroyed while we were in them, by us or
/// another owner (`muc <Destroyed>`, XEP-0045 10.9, with the venue its owner
/// named), or found gone when libtacky went to join one by itself
/// (`muc <Gone>`: an autojoin bookmark a destroy left behind). Kept
/// app-wide, because both come while the room's chat is usually closed —
/// `<Gone>` at sign-in — and the chat opened later must not offer a Join
/// that would make the room again, empty (`RoomPresentation.gate`). A join
/// that gets in (the user's own, which makes the room anew) clears it.
@MainActor
final class DestroyedRooms {
    struct End: Equatable, Sendable {
        /// The room its owner pointed to (the destroy's `jid`), "" for none.
        let altRoom: String
        /// The destroy's reason, "" for none.
        let reason: String
    }

    private var rows: [String: End] = [:]

    /// The room's end, if it is destroyed; `room` bare or a chat JID.
    func end(account: String, room: String) -> End? {
        rows[Self.key(account, room)]
    }

    /// Fold one room event of `account` in.
    func apply(_ event: RoomEvent, account: String) {
        switch event {
        case .destroyed(let room, let altRoom, let reason):
            rows[Self.key(account, room)] = End(altRoom: altRoom, reason: reason)

        case .gone(let room):
            // A <Gone> after a <Destroyed> keeps the venue the destroy named.
            let key = Self.key(account, room)
            if rows[key] == nil { rows[key] = End(altRoom: "", reason: "") }

        case .joined(let room, _):
            rows[Self.key(account, room)] = nil

        default:
            break
        }
    }

    private static func key(_ account: String, _ room: String) -> String {
        "\(account.lowercased())\n\(RoomAddress.room(room))"
    }
}
