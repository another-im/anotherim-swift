import Foundation

/// Whether a chat row is shown under a tag: the rule of the backend's `tags
/// match`, applied here to the rows the list already holds rather than asked
/// after every burst (anotherim-js's ui/src/state/tag-filter.ts, which a
/// catch-up's 250 ms bursts would otherwise turn into a request per burst
/// per folder). Every key `TagFilter` has is a field of the row, roster
/// groups included (`ChatEntry.groups`), so nothing is left to ask.
///
/// It mirrors tags.tcl's `Matches` key for key, as tag-filter.ts does, and
/// must stay in step with it: a tag that shows one set of chats here and
/// another to `tags match` (or to another client) is a bug in whichever
/// side moved.
///
/// The order (libtacky 1.1.5, docs/protocol/tags-0.md): `exclude`,
/// `accounts`, `unread`, `muted` (and the host's `online`) hold for every
/// chat, a chosen one too; a chat in `chats` is then shown; any other is
/// shown when the selectors (`groups`, `jid`, `kind`, `bot`, `channel`) all
/// hold, and -- with no selector -- only when the tag chose no chats. A key
/// this version does not know is ignored, as the backend ignores it.
enum ChatListTagFilter {
    /// The criteria that pick chats (tags.tcl's SELECTOR_KEYS).
    static let selectors = ["groups", "jid", "kind", "bot", "channel"]

    /// Whether `row` of `account` is shown under a tag of `filter` (the
    /// filter's object as it came, `TagFilter.raw`, so a Tcl boolean word
    /// and the host's `online` key read as on web); an empty filter matches
    /// everything.
    ///
    /// - `unread` is the real count (`unread`), not the mark
    ///   (`marked_unread`), as tags.tcl reads it.
    /// - `muted` is the mute with its expiry applied (`isMuted(at:)`).
    /// - `online` is anotherim-js's (the tag editor's "Offline contacts"):
    ///   true leaves out a one-to-one chat whose contact is offline; a room,
    ///   a room's private chat and the self chat are unaffected.
    static func matches(_ filter: JSONValue, row: ChatEntry, account: String, at now: Date = Date()) -> Bool {
        let bare = chatKey(row.jid)
        if strings(filter["exclude"]).contains(bare) { return false }
        let accounts = strings(filter["accounts"])
        if !accounts.isEmpty, !accounts.contains(normalized(account)) { return false }
        if !filter["unread"].isNull, (row.unread > 0) != filter["unread"].boolValue { return false }
        if !filter["muted"].isNull, row.isMuted(at: now) != filter["muted"].boolValue { return false }
        if filter["online"].boolValue, !isOnline(row, account: account) { return false }

        let chosen = strings(filter["chats"])
        if chosen.contains(bare) { return true }
        if !chosen.isEmpty, !selectors.contains(where: { hasValue(filter[$0]) }) { return false }

        let kind = filter["kind"].stringValue
        if !kind.isEmpty, row.kind != kind { return false }
        if hasValue(filter["bot"]), row.raw["bot"].boolValue != filter["bot"].boolValue { return false }
        if hasValue(filter["channel"]), row.raw["channel"].boolValue != filter["channel"].boolValue { return false }
        let pattern = filter["jid"].stringValue
        if !pattern.isEmpty, !globMatches(pattern, bare) { return false }
        let groups = strings(filter["groups"], lowercased: false)
        if !groups.isEmpty {
            let mine = Set(strings(row.raw["groups"], lowercased: false))
            if !groups.contains(where: mine.contains) { return false }
        }
        return true
    }

    /// A chat as `chats` and `exclude` name it: its JID with a room's `?join`
    /// taken off, lowercased (tags.tcl's Matches; `tags set` keeps the lists so).
    static func chatKey(_ jid: String) -> String {
        ChatEntry.stripJoin(jid).lowercased()
    }

    /// Tcl's `string match -nocase` for the two wildcards a tag's address
    /// pattern uses: `*` any run, `?` any one character; everything else
    /// stands for itself. Anchored at both ends.
    static func globMatches(_ pattern: String, _ text: String) -> Bool {
        let pattern = Array(pattern.lowercased())
        let text = Array(text.lowercased())
        var pIndex = 0
        var tIndex = 0
        // The last `*` and the text position it was tried at, to widen on a miss.
        var star: (pattern: Int, text: Int)?
        while tIndex < text.count {
            if pIndex < pattern.count, pattern[pIndex] == "*" {
                star = (pIndex, tIndex)
                pIndex += 1
            } else if pIndex < pattern.count, pattern[pIndex] == "?" || pattern[pIndex] == text[tIndex] {
                pIndex += 1
                tIndex += 1
            } else if let last = star {
                pIndex = last.pattern + 1
                tIndex = last.text + 1
                star = (last.pattern, last.text + 1)
            } else {
                return false
            }
        }
        while pIndex < pattern.count, pattern[pIndex] == "*" {
            pIndex += 1
        }
        return pIndex == pattern.count
    }

    /// Whether `row` passes `online`: a room, a private chat in one, the
    /// self chat, or a contact with some presence that is not offline.
    private static func isOnline(_ row: ChatEntry, account: String) -> Bool {
        if row.groupchat || isPrivateInRoom(row) { return true }
        if row.selfChat || chatKey(row.jid) == normalized(account) { return true }
        let presence = row.raw["presence"].stringValue
        return !presence.isEmpty && presence != "offline"
    }

    /// anotherim-js's `isPm`: the row's flag, else a resource on a JID that
    /// is no room's -- but not a secret chat's, whose JID has one too.
    private static func isPrivateInRoom(_ row: ChatEntry) -> Bool {
        if row.kind == "secret" || row.kind == "mtproto" { return false }
        return row.raw["pm"].boolValue || (!row.groupchat && row.jid.contains("/") && !row.jid.hasSuffix("?join"))
    }

    private static func hasValue(_ value: JSONValue) -> Bool {
        if let array = value.array { return !array.isEmpty }
        return !value.isNull && value.string != ""
    }

    private static func strings(_ value: JSONValue, lowercased: Bool = true) -> [String] {
        value.arrayValue.compactMap(\.string).map { lowercased ? $0.lowercased() : $0 }
    }

    /// tags.tcl's NormJid: the bare JID, lowercased.
    private static func normalized(_ jid: String) -> String {
        String(jid.trimmingCharacters(in: .whitespaces).split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
            .lowercased()
    }
}
