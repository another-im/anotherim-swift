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

    /// anotherim-js state/mute.ts `chatLevel`.
    init(entry: ChatEntry, now: Date = Date()) {
        if entry.isMutedByUser(at: now) {
            self = .off
        } else if entry.isQuiet(at: now) {
            self = .quiet
        } else if [.mentions, .mentionsUntil].contains(entry.roomNotifyMode(at: now)) {
            self = .mentions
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

/// The Notifications entry of a chat's menus (anotherim-js views/quiet-actions.ts
/// `levelItems`): All messages; for a room Mentions only; Quiet; Off with its
/// durations, silencing everything. The level in force is ticked, the entry says
/// which, with until when where it ends.
struct NotifyLevelMenu: View {
    let level: ChatNotifyLevel
    let isRoom: Bool
    /// When a level with an end ends.
    var until: Date?
    let onPick: (ChatNotifyChoice) -> Void

    var body: some View {
        Menu {
            tick(.all, choice: .all)
            if isRoom {
                tick(.mentions, choice: .mentions)
            }
            tick(.quiet, choice: .quiet)
            Menu {
                ForEach(MuteChoice.all) { choice in
                    Button(choice.title) { onPick(.off(choice)) }
                }
            } label: {
                Label(ChatNotifyLevel.off.title, systemImage: level == .off ? "checkmark" : "bell.slash")
            }
        } label: {
            Text(String(localized: "Chat.notify.title", defaultValue: "Notifications"))
            Text(subtitle)
            Image(systemName: level.systemImage)
        }
    }

    private func tick(_ shown: ChatNotifyLevel, choice: ChatNotifyChoice) -> some View {
        Button {
            onPick(choice)
        } label: {
            Label(shown.title, systemImage: level == shown ? "checkmark" : shown.systemImage)
        }
    }

    private var subtitle: String {
        guard let until, level == .off || level == .mentions else { return level.title }
        let time = ChatNotifyLevel.endWords(until)
        return String(localized: "Chat.notify.until", defaultValue: "\(level.title) until \(time)")
    }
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
