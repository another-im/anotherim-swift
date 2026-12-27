import Foundation

/// Whether a chat row is shown under a folder: applied to the rows the list
/// already holds, not asked after every burst. The folders are the hosts' own
/// data since libtacky 1.3 (the sync store's `workspaces`), so the rule is
/// anotherim-js's ui/src/state/tag-filter.ts `tagMatches`, itself what
/// tags.tcl's `Matches` was; a folder that shows one set of chats here and
/// another there is a bug in whichever side moved.
///
/// The order (docs/protocol/tags-0.md §3a): `skip_accounts`, `exclude`,
/// `accounts`, `unread`, `muted` (and the hosts' `online`) hold for every
/// chat, a chosen one too; a chat in `chats` or under a rule of
/// `room_categories` is then shown; with neither hit and no selector, a
/// folder that names chats or rules shows nothing else; then `skip_types` and
/// `skip_domains` leave out, and the selectors (`types`, `domains`, `kind`,
/// `bot`, `channel`, `jid`, `groups`) must all hold. A key this version does
/// not know is ignored.
enum ChatListTagFilter {
    /// The criteria that pick chats (tags.tcl's SELECTOR_KEYS).
    static let selectors = ["groups", "jid", "kind", "bot", "channel", "types", "domains"]

    /// the channels of a MUX room on an account listed under these headings
    struct CategoryRule: Sendable {
        let account: String
        let room: String
        let categories: Set<String>

        init?(_ value: JSONValue) {
            guard let account = value["acc"].string, let room = value["room"].string, value["categories"].array != nil else { return nil }
            self.account = account.lowercased()
            self.room = room.lowercased()
            categories = Set(value["categories"].stringArray)
        }

        func takes(_ row: ChatEntry, account: String) -> Bool {
            let category = row.raw["mux_category"].stringValue.trimmingCharacters(in: .whitespaces)
            guard !category.isEmpty, categories.contains(category), account == self.account else { return false }
            return normalized(chatKey(row.raw["mux_room"].stringValue)) == room
        }
    }

    /// the accounts a chat was picked on, by the chat; one not named holds on every account
    struct Picks: Sendable {
        private var accounts: [String: Set<String>] = [:]

        init(_ values: JSONValue...) {
            for (chat, picked) in values.flatMap({ $0.objectValue }) {
                let picked = Set(strings(picked))
                guard !picked.isEmpty else { continue }
                accounts[chat.lowercased()] = accounts[chat.lowercased()]?.intersection(picked) ?? picked
            }
        }

        func hold(_ chat: String, on account: String) -> Bool {
            accounts[chat]?.contains(account) ?? true
        }
    }

    /// a tag's filter read once when the folders land, not per row and per chip count
    struct Compiled: Sendable {
        let skipAccounts: Set<String>
        let exclude: Set<String>
        let excludePicks: Picks
        let accounts: Set<String>
        let unread: Bool?
        let muted: Bool?
        let online: Bool
        let chosen: Set<String>
        let chosenPicks: Picks
        let rules: [CategoryRule]
        let hasSelector: Bool
        let skipTypes: Set<String>
        let skipDomains: [String]
        let types: Set<String>
        let domains: [String]
        let kind: String
        let bot: Bool?
        let channel: Bool?
        let pattern: [Character]?
        let groups: Set<String>

        /// `filter` as it came (`TagFilter.raw`), so a Tcl boolean word and
        /// the host's `online` key read as on web.
        init(_ filter: JSONValue) {
            skipAccounts = Set(words(filter["skip_accounts"]))
            exclude = Set(strings(filter["exclude"]))
            // `picked_on` is what `chat_accounts` and `exclude_accounts` were before anotherim-js 0.9
            excludePicks = Picks(filter["exclude_accounts"], filter["picked_on"]["exclude"])
            accounts = Set(strings(filter["accounts"]))
            unread = filter["unread"].isNull ? nil : filter["unread"].boolValue
            muted = filter["muted"].isNull ? nil : filter["muted"].boolValue
            online = filter["online"].boolValue
            chosen = Set(strings(filter["chats"]))
            chosenPicks = Picks(filter["chat_accounts"], filter["picked_on"]["chats"])
            rules = filter["room_categories"].arrayValue.compactMap(CategoryRule.init)
            hasSelector = selectors.contains { hasValue(filter[$0]) }
            skipTypes = Set(words(filter["skip_types"]))
            skipDomains = words(filter["skip_domains"])
            types = Set(words(filter["types"]))
            domains = words(filter["domains"])
            kind = filter["kind"].stringValue
            bot = hasValue(filter["bot"]) ? filter["bot"].boolValue : nil
            channel = hasValue(filter["channel"]) ? filter["channel"].boolValue : nil
            let pattern = filter["jid"].stringValue
            self.pattern = pattern.isEmpty ? nil : Array(pattern.lowercased())
            groups = Set(strings(filter["groups"], lowercased: false))
        }

        /// Whether `row` of `account` is shown under the tag; an empty
        /// filter matches everything.
        ///
        /// - `unread` is unread messages or the mark (`marked_unread`).
        /// - `muted` is the mute with its expiry applied (`isMuted(at:)`).
        /// - `online` is anotherim-js's (the tag editor's "Offline contacts"):
        ///   true leaves out a one-to-one chat whose contact is offline; a room,
        ///   a room's private chat and the self chat are unaffected.
        func matches(row: ChatEntry, account: String, at now: Date = Date()) -> Bool {
            let bare = chatKey(row.jid)
            let own = normalized(account)
            if skipAccounts.contains(own) { return false }
            if exclude.contains(bare), excludePicks.hold(bare, on: own) { return false }
            if !accounts.isEmpty, !accounts.contains(own) { return false }
            if let unread, (row.unread > 0 || row.markedUnread) != unread { return false }
            if let muted, row.isMuted(at: now) != muted { return false }
            if online, !isOnline(row, account: account) { return false }

            if chosen.contains(bare), chosenPicks.hold(bare, on: own) { return true }
            if rules.contains(where: { $0.takes(row, account: own) }) { return true }
            if !(chosen.isEmpty && rules.isEmpty), !hasSelector { return false }

            guard takesType(row), takesDomain(row) else { return false }
            if !kind.isEmpty, row.kind != kind { return false }
            if let bot, row.raw["bot"].boolValue != bot { return false }
            if let channel, row.isChannel != channel { return false }
            if let pattern, !globMatches(pattern, Array(bare.lowercased())) { return false }
            if !groups.isEmpty, groups.isDisjoint(with: strings(row.raw["groups"], lowercased: false)) { return false }
            return true
        }

        private func takesType(_ row: ChatEntry) -> Bool {
            if skipTypes.isEmpty, types.isEmpty { return true }
            let type = chatType(row)
            return !skipTypes.contains(type) && (types.isEmpty || types.contains(type))
        }

        private func takesDomain(_ row: ChatEntry) -> Bool {
            if skipDomains.isEmpty, domains.isEmpty { return true }
            let domain = domain(of: row.jid)
            return !domainHits(skipDomains, domain) && (domains.isEmpty || domainHits(domains, domain))
        }
    }

    /// the kind of chat `types` and `skip_types` name; `rooms` is a MUX room's channel
    static func chatType(_ row: ChatEntry) -> String {
        if row.kind == "secret" || row.kind == "mtproto" { return "secret" }
        if !row.raw["mux_room"].stringValue.isEmpty { return "rooms" }
        if row.kind == "muc" { return row.raw["channel"].boolValue ? "channels" : "groups" }
        return row.raw["bot"].boolValue ? "bots" : "people"
    }

    static func domain(of jid: String) -> String {
        let bare = normalized(ChatEntry.stripJoin(jid))
        return bare.lastIndex(of: "@").map { String(bare[bare.index(after: $0)...]) } ?? bare
    }

    /// `*.example.org` takes example.org and its subdomains
    static func domainHits(_ list: [String], _ domain: String) -> Bool {
        list.contains { $0.hasPrefix("*.") ? domain == $0.dropFirst(2) || domain.hasSuffix($0.dropFirst()) : domain == $0 }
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
        globMatches(Array(pattern.lowercased()), Array(text.lowercased()))
    }

    private static func globMatches(_ pattern: [Character], _ text: [Character]) -> Bool {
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
        if row.groupchat || row.isPrivateInRoom { return true }
        if row.selfChat || chatKey(row.jid) == normalized(account) { return true }
        let presence = row.raw["presence"].stringValue
        return !presence.isEmpty && presence != "offline"
    }

    private static func hasValue(_ value: JSONValue) -> Bool {
        if let array = value.array { return !array.isEmpty }
        return !value.isNull && value.string != ""
    }

    private static func strings(_ value: JSONValue, lowercased: Bool = true) -> [String] {
        value.arrayValue.compactMap(\.string).map { lowercased ? $0.lowercased() : $0 }
    }

    /// a list as the filter holds it: an array, or a string of words as an older host may keep one
    private static func words(_ value: JSONValue) -> [String] {
        guard value.array == nil else { return strings(value).filter { !$0.isEmpty } }
        return value.stringValue.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// tags.tcl's NormJid: the bare JID, lowercased.
    private static func normalized(_ jid: String) -> String {
        String(jid.trimmingCharacters(in: .whitespaces).split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
            .lowercased()
    }
}

extension ChatEntry {
    /// a room its network says is a broadcast channel (libtacky docs/protocol/room-1.md)
    var isChannel: Bool {
        raw["channel"].boolValue
    }
}
