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
