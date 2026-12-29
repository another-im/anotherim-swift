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
    ///
    /// The join's own word comes before an exit we heard earlier: after a
    /// kick, a rejoin on its way keeps the composer and a refused one says
    /// why with Try again, not "You are not in this group" with Join.
    /// A room that dropped out with the stream (`disconnected`) is gated as
    /// anotherim-js gates it, unless it is set to join: the connect rejoins
    /// it then, and the gate would come and go on every reconnect (§0 p. 4).
    static func gate(_ state: RoomState, autojoin: Bool, isOnline: Bool, verifying: Bool) -> Gate? {
        if state.isDestroyed, case .destroyed(let reason, let altRoom) = state.exit {
            return Gate(kind: .destroyed(altRoom: altRoom), why: described(
                String(localized: "Rooms.gate.destroyed", defaultValue: "This group was deleted"), reason: reason
            ))
        }
        guard isOnline else { return nil }
        if verifying, state.presence != .joined {
            return Gate(kind: .verify, why: String(localized: "Rooms.gate.verify", defaultValue: "This group asks you to verify before it lets you in"))
        }
        if let failure = state.joinFailure {
            return Gate(kind: .joinFailed(failure), why: failure.message)
        }
        if state.presence == .joining { return nil }
        let notJoined = Gate(kind: .notJoined, why: String(localized: "Rooms.gate.notJoined", defaultValue: "You are not in this group"))
        if state.exit != nil { return notJoined }
        if state.presence == .idle || state.presence == .disconnected, !autojoin { return notJoined }
        guard state.abilities.canRequestVoice else { return nil }
        return Gate(kind: .visitor, why: String(localized: "Rooms.gate.visitor", defaultValue: "Only members with a voice can write here"))
    }

    /// whether the event puts us out of the room to stay: we left, were put out or refused at the door, or the room is no
    /// more. a dropped stream and a service that restarts do not: the room is joined again by itself
    static func isOut(by event: RoomEvent, account: String) -> Bool {
        var isWanted = true
        switch event {
        case .left(_, _, let involuntary, _): isWanted = involuntary
        case .destroyed, .gone, .bookmarkState: break
        default: return false
        }
        var state = RoomState(room: event.room, account: account)
        state.apply(event)
        return isOut(state, autojoin: isWanted)
    }

    /// the same of the room's row, which alone tells of a leave asked for while we were out already
    static func isOut(_ entry: ChatEntry, account: String) -> Bool {
        guard entry.isRoom else { return false }
        var state = RoomState(room: RoomAddress.room(entry.jid), account: account)
        state.apply(entry: entry)
        return isOut(state, autojoin: entry.autojoin)
    }

    private static func isOut(_ state: RoomState, autojoin: Bool) -> Bool {
        guard state.exit != .serviceShutdown else { return false }
        switch gate(state, autojoin: autojoin, isOnline: true, verifying: false)?.kind {
        case .destroyed, .notJoined, .joinFailed(.banned), .joinFailed(.membersOnly): return true
        default: return false
        }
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
