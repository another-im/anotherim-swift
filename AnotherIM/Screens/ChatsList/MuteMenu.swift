import SwiftUI

/// One entry of the Mute submenu (NOTIFY.md §2): seconds from now, or forever.
struct MuteChoice: Identifiable, Equatable, Sendable {
    let id: String
    /// `nil` is forever (`until: "never"` on the wire).
    let untilSeconds: Int?

    var title: String {
        switch id {
        case "1h": return String(localized: "Chat.mute.hour", defaultValue: "1 hour")
        case "8h": return String(localized: "Chat.mute.eightHours", defaultValue: "8 hours")
        case "1d": return String(localized: "Chat.mute.day", defaultValue: "1 day")
        default: return String(localized: "Chat.mute.forever", defaultValue: "Forever")
        }
    }

    static let all: [MuteChoice] = [
        MuteChoice(id: "1h", untilSeconds: 3600),
        MuteChoice(id: "8h", untilSeconds: 8 * 3600),
        MuteChoice(id: "1d", untilSeconds: 24 * 3600),
        MuteChoice(id: "forever", untilSeconds: nil)
    ]
}

/// The Mute submenu, or Unmute when muted: the same entries on the chat row's
/// context menu and the chat header's menu. `onMute` sends
/// `chats mute {acc, jid, until}`, `onUnmute` unmutes (MuteActions.unmute).
/// A room's `roomLevel` adds "Every message" while it is on mentions only,
/// its default, which is not a mute: Unmute is offered only when silenced.
struct MuteMenuContent: View {
    let isMuted: Bool
    var roomLevel: RoomPresentation.NotificationMode?
    let onMute: (MuteChoice) -> Void
    let onUnmute: () -> Void

    var body: some View {
        if roomLevel == .mentions {
            Button(
                String(localized: "Chat.mute.everyMessage", defaultValue: "Every message"),
                systemImage: "bell",
                action: onUnmute
            )
        }
        if isMuted {
            Button(
                String(localized: "Chat.mute.unmute", defaultValue: "Unmute"),
                systemImage: "bell",
                action: onUnmute
            )
        } else {
            Menu {
                ForEach(MuteChoice.all) { choice in
                    Button(choice.title) {
                        onMute(choice)
                    }
                }
            } label: {
                Label(String(localized: "Chat.mute.title", defaultValue: "Mute"), systemImage: "bell.slash")
            }
        }
    }
}

/// The wire calls behind the menu, shared by the list and the chat screen.
enum MuteActions {
    static func mute(api: TackyAPI, owner: BareJID, jid: String, choice: MuteChoice) async {
        await api.chatMute(owner.rawValue, jid: jid, untilSeconds: choice.untilSeconds)
    }

    /// A room's `chats unmute` puts it back on its default, mentions only,
    /// which is how it came to look muted (BUG_89_room_unmute_keeps_muted):
    /// a room is unmuted to every message, `notify set -muted 0`.
    static func unmute(api: TackyAPI, owner: BareJID, jid: String) async {
        if jid.hasSuffix("?join") {
            await api.notifySet(owner.rawValue, chat: jid, muted: false)
        } else {
            await api.chatUnmute(owner.rawValue, jid: jid)
        }
    }

    /// A room's level from Group info: every message, mentions only (the
    /// room's default, `chats unmute`), or nothing (`chats mute` for ever).
    static func setLevel(_ mode: RoomPresentation.NotificationMode, api: TackyAPI, owner: BareJID, jid: String) async {
        switch mode {
        case .all: await unmute(api: api, owner: owner, jid: jid)
        case .mentions: await api.chatUnmute(owner.rawValue, jid: jid)
        case .none: await api.chatMute(owner.rawValue, jid: jid, untilSeconds: nil)
        }
    }
}
