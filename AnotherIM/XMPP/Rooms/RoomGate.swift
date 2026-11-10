import Foundation

// The gate over a group chat's composer, and the room row menu's status
// line: what anotherim-js says of a room we cannot write to.

extension RoomPresentation {
    // MARK: The gate (§5.4)

    /// What stands in place of the composer when we cannot write to the
    /// room, and the way back in (anotherim-js state/chat-actions.ts
    /// `roomGate`, views/room-gate.ts).
    struct Gate: Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            /// The room is no more: Remove, and the room its owner named
            /// (`altRoom`, "" for none) -- never Join, which would make it
            /// again, empty.
            case destroyed(altRoom: String)
            /// The join waits for the room's CAPTCHA, its sheet put away: Verify….
            case verify
            /// The room refused the join: Try again, and another nickname
            /// where that may get in.
            case joinFailed(RoomJoinError)
            /// Out of the room and not set to join it.
            case notJoined
            /// In, without a voice: ask for one.
            case visitor
        }

        let kind: Kind
        /// Why, in a line.
        let why: String
    }

    /// The gate for the room now; `nil` to write. A room on its way in, or
    /// set to join (autojoin, which the next connect joins), keeps the
    /// composer: libtacky sends a message after the join presence. An
    /// account that is not connected is no room's business -- its sends
    /// wait -- but a destroyed room says so regardless. `verifying`: a
    /// CAPTCHA challenge is held with its sheet put away.
    static func gate(_ state: RoomState, autojoin: Bool, isOnline: Bool, verifying: Bool) -> Gate? {
        if state.isDestroyed, case .destroyed(let reason, let altRoom) = state.exit {
            return Gate(kind: .destroyed(altRoom: altRoom), why: described(
                String(localized: "Rooms.gate.destroyed", defaultValue: "This group was deleted."), reason: reason
            ))
        }
        guard isOnline else { return nil }
        if verifying, state.presence != .joined {
            return Gate(kind: .verify, why: String(localized: "Rooms.gate.verify", defaultValue: "This group asks you to verify before it lets you in."))
        }
        let notJoined = Gate(kind: .notJoined, why: String(localized: "Rooms.gate.notJoined", defaultValue: "You are not in this group."))
        if state.exit != nil { return notJoined }
        if let failure = state.joinFailure {
            return Gate(kind: .joinFailed(failure), why: failure.message)
        }
        if state.presence == .idle, !autojoin { return notJoined }
        guard state.abilities.canRequestVoice else { return nil }
        return Gate(kind: .visitor, why: String(localized: "Rooms.gate.visitor", defaultValue: "Only members with a voice can write here."))
    }

    /// What a room row's menu says over its actions (anotherim-js
    /// state/chat-actions.ts `roomStatusLine`, after `ChatRowMenu.qml`):
    /// a refused join and why, a join on its way, a room cut off. States
    /// nobody can do anything about say nothing.
    static func rowStatusLine(_ entry: ChatEntry) -> String? {
        guard entry.isRoom else { return nil }
        switch entry.roomState {
        case "error":
            let failure = entry.roomError.isEmpty && entry.roomReason.isEmpty ? nil : RoomJoinError(condition: entry.roomError, text: entry.roomReason)
            guard let failure else { return String(localized: "Rooms.row.joinFailed", defaultValue: "Join failed") }
            return String(localized: "Rooms.row.joinFailedWhy", defaultValue: "Join failed: \(failure.message)")

        case "joining":
            return String(localized: "Rooms.status.joining", defaultValue: "Joining…")

        case "disconnected":
            return String(localized: "Rooms.status.offline", defaultValue: "Not connected")

        default:
            return nil
        }
    }
}
