import Foundation

/// How a room's notifications stand, read off its row (anotherim-js state/mute.ts `roomNotifyMode`):
/// every message, mentions only, silenced, the last two with or without an end.
enum RoomNotifyMode: Equatable, Sendable {
    case every, mentions, mentionsUntil, muted, mutedUntil
}

extension ChatEntry {
    /// nil for a 1:1 chat, and for a room whose row says nothing that can be read.
    func roomNotifyMode(at now: Date = Date()) -> RoomNotifyMode? {
        guard isRoom else { return nil }
        guard isMuted(at: now) else {
            if notify == "all" { return .every }
            // not flagged muted yet on mentions: libtacky's default for a room
            return notify == "mentions" && !muted ? .mentions : nil
        }
        let timed = muteEnd != nil
        if notify == "mentions" { return timed ? .mentionsUntil : .mentions }
        if notify == "none" || notify == "all" || timed { return timed ? .mutedUntil : .muted }
        return nil
    }

    /// Muted beyond what the chat's kind starts with: what Unmute and the crossed bell answer to
    /// (anotherim-js `isMutedByUser`). A room starts on mentions only, which is no choice; it counts
    /// only silenced. `isMuted` stays what the counts and the push filters read.
    func isMutedByUser(at now: Date = Date()) -> Bool {
        guard isMuted(at: now) else { return false }
        guard isRoom else { return true }
        return [.muted, .mutedUntil].contains(roomNotifyMode(at: now))
    }
}
