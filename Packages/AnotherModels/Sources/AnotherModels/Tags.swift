import Foundation

/// A tag's display filters (libtacky's TagFilter, `tags match`): a chat in
/// `exclude` never shows; `accounts`, `unread` and `muted` hold for every
/// chat; a chat in `chats` then shows; any other shows when the selectors
/// (`groups`, `jid`, `kind`) all hold, and, with none, only while `chats`
/// is empty. Chats are bare JIDs, lowercased, a room without `?join`.
public struct TagFilter: Hashable, Sendable {
    public var accounts: [String] = []
    public var chats: [String] = []
    public var exclude: [String] = []
    /// Roster groups, any of which will do.
    public var groups: [String] = []
    /// A glob of the chat's address (`*`, `?`); "" for any.
    public var jid = ""
    /// `chat` (people) or `muc` (groups); "" for both.
    public var kind = ""
    public var unread: Bool?
    public var muted: Bool?

    public init() {}

    public func matches(_ chat: ChatSummary) -> Bool {
        let bare = chat.id.jid.lowercased()
        if exclude.contains(bare) { return false }
        if !accounts.isEmpty, !accounts.contains(chat.id.account.lowercased()) { return false }
        if let unread, (chat.unread > 0 || chat.unreadMentions > 0) != unread { return false }
        if let muted, (chat.mute != nil) != muted { return false }
        if chats.contains(bare) { return true }
        let selected = !groups.isEmpty || !jid.isEmpty || !kind.isEmpty
        if !chats.isEmpty, !selected { return false }
        if !kind.isEmpty, (chat.isRoom ? "muc" : "chat") != kind { return false }
        if !jid.isEmpty, !Self.glob(jid, bare) { return false }
        if !groups.isEmpty, !groups.contains(where: chat.groups.contains) { return false }
        return true
    }

    /// `*` any run, `?` any one character, everything else itself; case aside.
    static func glob(_ pattern: String, _ text: String) -> Bool {
        let pattern = Array(pattern.lowercased()), text = Array(text)
        var memo: [Int: Bool] = [:]
        func match(_ p: Int, _ t: Int) -> Bool {
            if let known = memo[p * (text.count + 1) + t] { return known }
            let result: Bool = if p == pattern.count { t == text.count }
                else if pattern[p] == "*" { match(p + 1, t) || (t < text.count && match(p, t + 1)) }
                else { t < text.count && (pattern[p] == "?" || pattern[p] == text[t]) && match(p + 1, t + 1) }
            memo[p * (text.count + 1) + t] = result
            return result
        }
        return match(0, 0)
    }
}

/// A tag of the user's (Telegram's folder): a name over a filter, synced to
/// the user's other devices by the backend.
public struct ChatTag: Identifiable, Hashable, Sendable {
    /// "" for one not saved yet.
    public var id: String
    public var name: String
    public var filter: TagFilter

    public init(id: String = "", name: String, filter: TagFilter = TagFilter()) {
        (self.id, self.name, self.filter) = (id, name, filter)
    }
}
