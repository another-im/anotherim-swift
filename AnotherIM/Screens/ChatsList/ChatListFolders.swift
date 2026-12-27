import Foundation

/// One folder over the chat list: a backend tag (`tags list`, tags.tcl).
/// The built-in three (`all`, `unread`, `groupchats`) are judged here from
/// the rows as web draws them; a custom one by its filter, applied here too
/// (`ChatListTagFilter`, as `tags match` applies it). A connected bridge's is made on this device (`ChatBridgeTabs`)
/// and is as little the user's to change as the built-in three.
struct ChatListFolder: Identifiable, Equatable, Sendable {
    static let allID = "all"
    static let unreadID = "unread"
    static let groupsID = "groupchats"

    static let builtIn = [
        ChatListFolder(id: allID, name: "All", builtin: true),
        ChatListFolder(id: unreadID, name: "Unread", builtin: true),
        ChatListFolder(id: groupsID, name: "Groups", builtin: true)
    ]

    let id: String
    let name: String
    let builtin: Bool

    init(id: String, name: String, builtin: Bool) {
        self.id = id
        self.name = name
        self.builtin = builtin
    }

    init(_ tag: TackyTypes.Tag) {
        self.init(id: tag.id, name: tag.name, builtin: tag.builtin)
    }

    /// A built-in's name comes in English and is the host's to translate, by its id.
    var title: String {
        guard builtin else { return name }
        switch id {
        case Self.allID: return String(localized: "ChatsList.folder.all", defaultValue: "All")
        case Self.unreadID: return String(localized: "ChatsList.folder.unread", defaultValue: "Unread")
        case Self.groupsID: return String(localized: "ChatsList.folder.groups", defaultValue: "Groups")
        default: return name
        }
    }
}

extension ChatsListViewModel {
    /// Whether a folder draws a row: a custom one by its filter (the tag's
    /// `filter` as it came, compiled); an id with no filter, all.
    nonisolated static func folder(_ id: String, shows item: ChatListItem, filter: ChatListTagFilter.Compiled?, at now: Date = Date()) -> Bool {
        switch id {
        case ChatListFolder.allID: return true
        case ChatListFolder.unreadID: return item.entry.unread > 0 || item.entry.markedUnread
        case ChatListFolder.groupsID: return item.entry.isRoom

        default:
            guard let filter else { return true }
            return filter.matches(row: item.entry, account: item.owner.rawValue, at: now)
        }
    }

    /// Whether a row counts on its folder's chip: something unread that
    /// would alert. A muted chat counts only for a mention, so a room on
    /// mentions only (its default) is counted when it names us.
    nonisolated static func alertsUnread(_ entry: ChatEntry, at now: Date = Date()) -> Bool {
        entry.markedUnread || (entry.unread > 0 && (!entry.isMuted(at: now) || entry.unreadMentions > 0))
    }
}

/// One message the chat list's search found, and the chat it sits in.
struct ChatListMessageHit: Identifiable, Equatable, Sendable {
    /// Shorter queries are not looked for in the messages, only in the chats' names.
    static let minimumQuery = 2
    /// How long the typing rests before the store is asked.
    static let typingPause: Duration = .milliseconds(300)
    /// Per account: the first page is enough for a list under the chats.
    static let pageSize = 30

    let owner: BareJID
    /// As `message search` names it (`chat_jid`).
    let chatJID: String
    let message: TackyMessage

    var id: String {
        "\(owner.rawValue)|\(chatJID)|\(message.timestamp)"
    }
}
