import SwiftUI

/// One folder over the chat list: a backend tag (`tags list`, tags.tcl).
/// The built-in three (`all`, `unread`, `groupchats`) are judged here from
/// the rows as web draws them; a custom one by its filter, applied here too
/// (`ChatListTagFilter`, as `tags match` applies it). A connected bridge's is made on this device (`ChatBridgeTabs`)
/// and is as little the user's to change as the built-in three.
struct ChatListFolder: Identifiable, Equatable, Sendable {
    static let allID = "all"
    static let unreadID = "unread"
    static let groupsID = "groupchats"
    /// `isSplit` in an own folder's filter, where anotherim-js leaves a key it does not know as it came
    static let splitKey = "split_accounts"

    static let builtIn = [
        ChatListFolder(id: allID, name: "All", builtin: true, icon: .system("tray.full")),
        ChatListFolder(id: unreadID, name: "Unread", builtin: true, icon: .system("message.badge")),
        ChatListFolder(id: groupsID, name: "Groups", builtin: true, icon: .system("person.2"))
    ]

    let id: String
    let name: String
    let builtin: Bool
    let icon: ChatFolderIcon
    /// a section for each account, else one list of them all
    var isSplit = false

    init(id: String, name: String, builtin: Bool, icon: ChatFolderIcon = .folder) {
        self.id = id
        self.name = name
        self.builtin = builtin
        self.icon = icon
    }

    /// `network` is the bridge's an own folder shows alone
    init(_ tag: TackyTypes.Tag, network: ChatNetwork? = nil) {
        let builtIn = Self.builtIn.first { tag.builtin && $0.id == tag.id }?.icon
        let own = tag.filter.symbol.flatMap(ChatFolderIcon.init(symbol:)) ?? network.map(ChatFolderIcon.network)
        self.init(id: tag.id, name: tag.name, builtin: tag.builtin, icon: builtIn ?? own ?? .folder)
        isSplit = tag.filter.raw[Self.splitKey].boolValue
    }

    /// the named ones in that order, the rest after them as they came
    static func ordered(_ folders: [ChatListFolder], by ids: [String]) -> [ChatListFolder] {
        let place = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return folders.enumerated()
            .sorted { (place[$0.element.id] ?? .max, $0.offset) < (place[$1.element.id] ?? .max, $1.offset) }
            .map(\.element)
    }

    /// the count beside its name; All's is the Chats tab's own
    func unread(in counts: [String: Int]) -> Int {
        id == Self.allID ? 0 : counts[id] ?? 0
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

/// What stands over a folder's name in the wide window's rail.
enum ChatFolderIcon: Equatable, Sendable {
    case system(String)
    case network(ChatNetwork)
    /// the glyph anotherim-js's editor gave the folder, synced with it (tags-0.md `symbol`)
    case glyph(String)

    static let folder = Self.system("folder")

    init?(symbol: String) {
        guard let glyph = symbol.trimmingCharacters(in: .whitespaces).first else { return nil }
        // drawn as text, as anotherim-js draws it, never as a colour emoji
        self = .glyph(String(String.UnicodeScalarView(glyph.unicodeScalars.filter { !$0.properties.isVariationSelector })) + "\u{FE0E}")
    }

    /// a glyph is drawn larger: the font's are smaller than the symbols of its size
    @MainActor var text: Text {
        switch self {
        case .system(let name): Text(Image(systemName: name))
        case .network(let network): Text(network.image)
        case .glyph(let glyph): Text(verbatim: glyph).font(SharedStyle.Fonts.title)
        }
    }
}

/// A folder's rows as they are drawn: one list of every account's, or each account's in turn.
struct ChatListRows: Equatable, Sendable {
    /// top to bottom
    let items: [ChatListItem]
    let byAccount: [BareJID: [ChatListItem]]
    let accounts: [BareJID]
    let isSplit: Bool

    init(_ shown: [ChatListItem] = [], isSplit: Bool = false) {
        let sorted = ChatsListViewModel.sorted(shown)
        let byAccount = Dictionary(grouping: sorted, by: \.owner)
        let accounts = byAccount.keys.sorted()
        self.byAccount = byAccount
        self.accounts = accounts
        self.isSplit = isSplit
        if isSplit {
            items = accounts.flatMap { byAccount[$0] ?? [] }
        } else if accounts.count > 1, sorted.count(where: \.isSelfChat) > 1 {
            items = sorted.map { $0.isSelfChat ? $0.namedByAccount : $0 }
        } else {
            items = sorted
        }
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.isSplit == rhs.isSplit && lhs.items == rhs.items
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
