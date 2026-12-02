import Foundation

/// The list's unread, counted from every row the backend gave: the tab's badge (anotherim-js's unread.ts),
/// the icon's count by chat thread, the Mac's menu bar dot, and when the soonest timed mute ends.
@MainActor
struct ChatListTally: Equatable {
    var total: UInt64 = 0
    var byThread: [String: Int] = [:]
    var menuBar = false
    var soonestMuteEnd: Date?

    /// Listed, unblocked chats count, a muted one not at all -- mentions in it included, since a muted chat
    /// is quiet whatever it holds; the menu bar still shows a mention in one.
    init(rows: [BareJID: [String: ChatListItem]], at now: Date, isBlocked: (String, BareJID) -> Bool) {
        for (owner, chats) in rows {
            for entry in chats.values.lazy.map(\.entry) where entry.muted {
                if let end = Self.timedMuteEnd(entry, after: now), soonestMuteEnd.map({ end < $0 }) ?? true {
                    soonestMuteEnd = end
                }
            }
            for entry in chats.values.lazy.map(\.entry)
            where entry.unread > 0 && ChatsListViewModel.isListed(entry) && !isBlocked(entry.bareJID, owner) {
                if entry.isMuted(at: now) {
                    menuBar = menuBar || entry.unreadMentions > 0
                    continue
                }
                menuBar = true
                let (value, overflow) = total.addingReportingOverflow(UInt64(entry.unread))
                total = overflow ? UInt64.max : value
                byThread[ChatNotificationWithdrawal.thread(account: owner, chat: entry.bareJID), default: 0] += entry.unread
            }
        }
    }

    /// When a row's timed mute ends, if it is still to come.
    static func timedMuteEnd(_ entry: ChatEntry, after now: Date) -> Date? {
        guard !entry.mutedUntil.isEmpty, entry.mutedUntil != "never",
              let end = dateFromWireStamp(.string(entry.mutedUntil)), end > now else { return nil }
        return end
    }
}
