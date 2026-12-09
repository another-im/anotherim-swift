import Foundation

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
    /// `notify set -muted 0 -quiet 0`; a room's mentions only `chats unmute`; quiet
    /// `notify set -muted 0 -quiet 1`; off `chats mute`, a room's mentions included.
    static func apply(_ choice: ChatNotifyChoice, api: TackyAPI, owner: BareJID, jid: String) async {
        let acc = owner.rawValue
        let isRoom = jid.hasSuffix("?join")
        switch choice {
        case .all:
            await api.notifySet(acc, chat: jid, muted: false, quiet: false)

        case .mentions:
            await api.chatUnmute(acc, jid: jid)

        case .quiet:
            await api.notifySet(acc, chat: jid, muted: false, quiet: true)

        case .off(let duration):
            await api.chatMute(acc, jid: jid, untilSeconds: duration.untilSeconds, mentions: isRoom ? false : nil)
        }
    }
}
