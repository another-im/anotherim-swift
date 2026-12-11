import Foundation

extension ChatsListViewModel {
    /// The list as one flat run of lines: per account its title (with more than one), the strangers whose
    /// messages were dropped, the first few unless shown all, and its chats with a room's channels as one row.
    func lines(of chats: [BareJID: [ChatListItem]], muc2: Muc2Store, strangersExpanded: Set<BareJID>) -> [ChatListLine] {
        let owners = chats.keys.sorted()
        var next: [ChatListLine] = []
        for owner in owners {
            if owners.count > 1 {
                next.append(.account(owner))
            }
            let strangers = blockedStrangers.rows(owner)
            let expanded = strangersExpanded.contains(owner)
            next += strangers.prefix(expanded ? strangers.count : BlockedStrangers.shown).map { ChatListLine.stranger(owner, $0.jid) }
            if strangers.count > BlockedStrangers.shown {
                next.append(.strangersMore(owner))
            }
            next += Muc2Rules.group(chats[owner] ?? [], owner: owner, source: muc2.groupingSource(owner)).map { item in
                switch item {
                case .row(let chat): ChatListLine.chat(chat)
                case .head(let head): ChatListLine.room(head)
                }
            }
        }
        return next
    }
}
