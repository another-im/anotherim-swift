import SwiftUI

/// The Mute submenu, or Unmute when muted (NOTIFY.md §2), one list for every menu that has it. A room on
/// mentions only, its default and not a mute, also gets "Every message"; Unmute only when silenced.
enum ChatMuteMenu {
    static func entries(
        isMuted: Bool,
        roomLevel: RoomPresentation.NotificationMode?,
        onMute: @escaping (MuteChoice) -> Void,
        onUnmute: @escaping () -> Void
    ) -> [KitMenuEntry] {
        var entries: [KitMenuEntry] = []
        if roomLevel == .mentions {
            entries.append(.item(KitMenuItem(
                id: "mute.every",
                title: String(localized: "Chat.mute.everyMessage", defaultValue: "Every message"),
                systemImage: "bell",
                action: onUnmute
            )))
        }
        if isMuted {
            entries.append(.item(KitMenuItem(
                id: "mute.off",
                title: String(localized: "Chat.mute.unmute", defaultValue: "Unmute"),
                systemImage: "bell",
                action: onUnmute
            )))
        } else {
            entries.append(.item(KitMenuItem(
                id: "mute",
                title: String(localized: "Chat.mute.title", defaultValue: "Mute"),
                systemImage: "bell.slash",
                children: MuteChoice.all.map { choice in
                    .item(KitMenuItem(id: "mute." + choice.id, title: choice.title) { onMute(choice) })
                }
            )))
        }
        return entries
    }
}

/// The same entries in a system menu: the chat's header menu, a contact's page.
struct MuteMenuContent: View {
    let isMuted: Bool
    var roomLevel: RoomPresentation.NotificationMode?
    let onMute: (MuteChoice) -> Void
    let onUnmute: () -> Void

    var body: some View {
        KitSystemMenu(entries: ChatMuteMenu.entries(isMuted: isMuted, roomLevel: roomLevel, onMute: onMute, onUnmute: onUnmute))
    }
}

/// "Notifications" in a row's and a chat's menu (style guide 4в25): the level in force under it, with its end
/// when it has one; inside All messages, a group's Mentions only, Quiet, Off ▸ its times, the one in force ticked.
enum ChatNotifyMenu {
    static func entries(level: ChatNotifyLevel, isRoom: Bool, end: Date?, onChoose: @escaping (ChatNotifyChoice) -> Void) -> [KitMenuEntry] {
        var children: [KitMenuEntry] = [
            .item(KitMenuItem(id: "notify.all", title: ChatNotifyLevel.all.title, systemImage: ChatNotifyLevel.all.systemImage, isChecked: level == .all) {
                onChoose(.all)
            })
        ]
        if isRoom {
            children.append(.item(KitMenuItem(id: "notify.mentions", title: ChatNotifyLevel.mentions.title, systemImage: "at", isChecked: level == .mentions) {
                onChoose(.mentions)
            }))
        }
        children.append(.item(KitMenuItem(id: "notify.quiet", title: ChatNotifyLevel.quiet.title, systemImage: ChatNotifyLevel.quiet.systemImage, isChecked: level == .quiet) {
            onChoose(.quiet)
        }))
        children.append(.item(KitMenuItem(
            id: "notify.off",
            title: ChatNotifyLevel.off.title,
            systemImage: ChatNotifyLevel.off.systemImage,
            isChecked: level == .off,
            children: MuteChoice.all.map { choice in
                .item(KitMenuItem(id: "notify.off." + choice.id, title: choice.title) { onChoose(.off(choice)) })
            }
        )))
        return [.item(KitMenuItem(
            id: "notify",
            title: String(localized: "Chat.notify.title", defaultValue: "Notifications"),
            subtitle: subtitle(level, end: end),
            systemImage: level.systemImage,
            children: children
        ))]
    }

    /// "Off until 18:00", "Quiet", "All messages"
    static func subtitle(_ level: ChatNotifyLevel, end: Date?) -> String {
        guard let end, level == .off || level == .mentions else { return level.title }
        return String(localized: "Chat.notify.until", defaultValue: "\(level.title) until \(ChatNotifyLevel.endWords(end))")
    }
}

/// A row's mark for its level (style guide 4в25): the crossed bell off, the crossed speaker quiet, the bell a group
/// on every message, "@" a group on mentions until a time; a group on its own default, mentions only, none.
enum ChatNotifyMark: Equatable {
    case off
    case quiet
    case every
    case mentionsUntil

    init?(entry: ChatEntry, now: Date = Date()) {
        switch ChatNotifyLevel(entry: entry, now: now) {
        case .off: self = .off
        case .quiet: self = .quiet
        case .all where entry.isRoom: self = .every
        case .mentions where entry.muteEnd != nil: self = .mentionsUntil
        default: return nil
        }
    }

    var systemImage: String {
        switch self {
        case .off: "bell.slash.fill"
        case .quiet: "speaker.slash.fill"
        case .every: "bell.fill"
        case .mentionsUntil: "at"
        }
    }

    var label: String {
        switch self {
        case .off: String(localized: "ChatsList.muted", defaultValue: "Muted")
        case .quiet: ChatNotifyLevel.quiet.title
        case .every: ChatNotifyLevel.all.title
        case .mentionsUntil: ChatNotifyLevel.mentions.title
        }
    }
}
