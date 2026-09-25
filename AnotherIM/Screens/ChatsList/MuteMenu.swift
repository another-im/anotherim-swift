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
/// `chats mute {acc, jid, until}`, `onUnmute` sends `chats unmute`.
struct MuteMenuContent: View {
    let isMuted: Bool
    let onMute: (MuteChoice) -> Void
    let onUnmute: () -> Void

    var body: some View {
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

    static func unmute(api: TackyAPI, owner: BareJID, jid: String) async {
        await api.chatUnmute(owner.rawValue, jid: jid)
    }
}
