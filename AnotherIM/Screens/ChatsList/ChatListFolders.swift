import SwiftUI

/// a workspace to make or change, asked from outside the list (the wide window's rail)
enum ChatWorkspaceEditRequest: Equatable {
    case new
    case edit(ChatWorkspace)
}

/// one workspace: a named set of rules with a symbol and a colour, kept on this device (`ChatWorkspaceStore`).
/// everything is the built-in `all`; the other two built-ins are tabs inside a workspace
struct ChatWorkspace: Identifiable, Equatable, Sendable {
    static let everythingID = ChatListFolder.allID
    static let everything = ChatWorkspace(id: everythingID, name: "", symbol: nil, color: nil)

    let id: String
    let name: String
    let symbol: String?
    let color: String?
    /// its rules as they came, every key, for the editor to keep what it does not show
    let filter: JSONValue

    init(id: String, name: String, symbol: String?, color: String?, filter: JSONValue = .null) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.color = color
        self.filter = filter
    }

    /// a stored record, `{"id", "name", "filter"}`; nil for one with no id or no name
    init?(_ record: JSONValue) {
        guard let id = record["id"].string, !id.isEmpty, let name = record["name"].string, !name.isEmpty else { return nil }
        let filter = record["filter"]
        self.init(id: id, name: name, symbol: filter["symbol"].string, color: filter["color"].string, filter: filter)
    }

    var isEverything: Bool { id == Self.everythingID }

    /// whether the row is in this workspace (libtacky's rule, `ChatWorkspaceMatch`)
    func holds(_ entry: ChatEntry, account: String, at now: Date = Date()) -> Bool {
        isEverything || ChatWorkspaceMatch.matches(filter, row: entry, account: account, at: now)
    }

    /// a contact with no conversation yet that the workspace still shows: one of a contact group it picks.
    /// kinds alone would bring the whole roster in
    func picksWithoutConversation(_ entry: ChatEntry) -> Bool {
        guard !entry.jid.isEmpty, !entry.closed, !entry.isRoom else { return false }
        let groups = filter["groups"].stringArray
        return !groups.isEmpty && !Set(groups).isDisjoint(with: entry.raw["groups"].stringArray)
    }

    var title: String {
        isEverything ? String(localized: .chatsListTitle) : name
    }

    /// libtacky's palette names; the shade is the host's
    var tint: Color {
        switch color {
        case "blue": .blue
        case "green": .green
        case "teal": .teal
        case "purple": .purple
        case "pink": .pink
        case "red": .red
        case "orange": .orange
        default: .gray
        }
    }
}

/// one tab over the chat list, inside the workspace: all, unread, groups (libtacky's built-in three, judged here
/// from the rows) and each contact group the workspace's chats are in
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

    static let rosterGroupPrefix = "group:"

    /// a tab of a contact group (roster group) inside the workspace
    static func rosterGroup(_ name: String) -> ChatListFolder {
        ChatListFolder(id: rosterGroupPrefix + name, name: name, builtin: false)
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
    /// whether a tab inside the workspace draws a row
    nonisolated static func folder(_ id: String, shows item: ChatListItem) -> Bool {
        switch id {
        case ChatListFolder.allID: return true
        case ChatListFolder.unreadID: return item.entry.unread > 0 || item.entry.markedUnread
        case ChatListFolder.groupsID: return item.entry.isRoom

        case let id where id.hasPrefix(ChatListFolder.rosterGroupPrefix):
            return item.entry.raw["groups"].stringArray.contains(String(id.dropFirst(ChatListFolder.rosterGroupPrefix.count)))

        default:
            return true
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
