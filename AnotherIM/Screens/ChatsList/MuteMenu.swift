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

/// The wire calls behind the menu, shared by the list and the chat screen.
enum MuteActions {
    static func mute(api: TackyAPI, owner: BareJID, jid: String, choice: MuteChoice) async {
        await api.chatMute(owner.rawValue, jid: jid, untilSeconds: choice.untilSeconds)
    }

    /// Back on the level the chat had before the mute, a room's default, mentions only, when none is known.
    /// anotherim-js writes a mute into the room's bookmark too, which would keep it silent: then mentions only.
    static func unmute(api: TackyAPI, owner: BareJID, jid: String) async {
        guard let level = try? await api.chatUnmute(owner.rawValue, jid: jid) else { return }
        if level.source == "bookmark", level.muted == true, level.mentions == false {
            await mentionsOnly(api: api, owner: owner, jid: jid)
        }
    }

    /// A room on mentions only, whatever it was on: `chats unmute` leaves a room
    /// that is not muted as it is, and puts a muted one on its level before the mute.
    static func mentionsOnly(api: TackyAPI, owner: BareJID, jid: String) async {
        await api.notifySet(owner.rawValue, chat: jid, muted: true, mentions: true, until: "")
    }

    /// A room's level from Group info: every message, mentions only, or
    /// nothing (`chats mute` for ever).
    static func setLevel(_ mode: RoomPresentation.NotificationMode, api: TackyAPI, owner: BareJID, jid: String) async {
        switch mode {
        case .all: await api.notifySet(owner.rawValue, chat: jid, muted: false)
        case .mentions: await mentionsOnly(api: api, owner: owner, jid: jid)
        case .none: await api.chatMute(owner.rawValue, jid: jid, untilSeconds: nil)
        }
    }
}

// MARK: - Notification levels

/// A chat's notification level as its Notifications menu offers it
/// (anotherim-js state/mute.ts `chatLevel`): every message; a room's
/// mentions only (its default, for a time or not); quiet, every message
/// with no sound but a mention; off, silenced by the user for a time or not.
enum ChatNotifyLevel: Equatable, Sendable {
    case all
    case mentions
    case quiet
    case off

    init(entry: ChatEntry, now: Date = Date()) {
        if entry.isMuted(at: now) {
            self = entry.letsMentionsThrough ? .mentions : .off
        } else if entry.isQuiet(at: now) {
            self = .quiet
        } else {
            self = .all
        }
    }

    var title: String {
        switch self {
        case .all: String(localized: "Chat.notify.all", defaultValue: "All messages")
        case .mentions: String(localized: "Chat.notify.mentions", defaultValue: "Mentions only")
        case .quiet: String(localized: "Chat.notify.quiet", defaultValue: "Quiet")
        case .off: String(localized: "Chat.notify.off", defaultValue: "Off")
        }
    }

    var systemImage: String {
        switch self {
        case .off: "bell.slash"
        case .quiet: "speaker.slash"
        case .all, .mentions: "bell"
        }
    }
}

/// What the Notifications menu sets.
enum ChatNotifyChoice: Equatable, Sendable {
    case all
    case mentions
    case quiet
    case off(MuteChoice)
}

extension ChatNotifyLevel {
    /// A level's end in words: the time today, else the day and the time.
    static func endWords(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        calendar.isDate(date, inSameDayAs: now)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}

extension MuteActions {
    /// One level from the Notifications menu (anotherim-js `Mutes`): every message
    /// `notify set -muted 0 -quiet 0`; a room's mentions only `notify set -muted 1 -mentions 1 -until ""`; quiet
    /// `notify set -muted 0 -quiet 1`; off `chats mute`, a room's mentions included.
    static func apply(_ choice: ChatNotifyChoice, api: TackyAPI, owner: BareJID, jid: String) async {
        let acc = owner.rawValue
        let isRoom = jid.hasSuffix("?join")
        switch choice {
        case .all:
            await api.notifySet(acc, chat: jid, muted: false, quiet: false)

        case .mentions:
            await mentionsOnly(api: api, owner: owner, jid: jid)

        case .quiet:
            await api.notifySet(acc, chat: jid, muted: false, quiet: true)

        case .off(let duration):
            await api.chatMute(acc, jid: jid, untilSeconds: duration.untilSeconds, mentions: isRoom ? false : nil)
        }
    }
}

/// A chat row's notification mark beside the crossed bell's place (anotherim-js
/// `notifyMark`): the crossed speaker on a quiet chat, the bell on a room on every
/// message, an @ on a room on mentions only for a time; a room at its default,
/// mentions only for good, shows nothing.
struct ChatRowNotifyMark: View {
    let entry: ChatEntry
    let color: Color

    var body: some View {
        let level = ChatNotifyLevel(entry: entry)
        if level == .quiet {
            Image(systemName: "speaker.slash.fill")
                .font(SharedStyle.Fonts.rowDate)
                .foregroundStyle(color)
                .accessibilityLabel(ChatNotifyLevel.quiet.title)
        } else if entry.isRoom, level == .all {
            Image(systemName: "bell.fill")
                .font(SharedStyle.Fonts.rowDate)
                .foregroundStyle(color)
                .accessibilityLabel(String(localized: "ChatsList.everyMessage", defaultValue: "Notifies on every message"))
        } else if entry.isRoom, level == .mentions, let end = entry.muteEnd {
            Text(verbatim: "@")
                .font(SharedStyle.Fonts.rowDate)
                .foregroundStyle(color)
                .accessibilityLabel(String(
                    localized: "ChatsList.mentionsUntil", defaultValue: "Mentions only until \(ChatNotifyLevel.endWords(end))"
                ))
        }
    }
}
