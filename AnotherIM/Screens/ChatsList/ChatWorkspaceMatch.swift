import Foundation

/// whether a chat row is in a workspace: libtacky's rule (tags.tcl `Matches`, v1.3.0-rc4) applied to the rows
/// the list already holds, as anotherim-js does (ui/src/state/tag-filter.ts), so the list never asks
/// `workspaces match` after a burst. it follows libtacky key for key: a workspace showing other chats than
/// `workspaces match` is a bug here
enum ChatWorkspaceMatch {
    /// the keys that pick chats (tags.tcl SELECTOR_KEYS)
    static let selectors = ["groups", "jid", "kind", "bot", "channel", "types", "domains"]

    static func matches(_ filter: JSONValue, row: ChatEntry, account: String, at now: Date = Date()) -> Bool {
        let bare = chatKey(row.jid)
        let me = normalized(account)
        if strings(filter["skip_accounts"]).contains(me) { return false }
        if strings(filter["exclude"]).contains(bare), pickedOn(filter["exclude_accounts"], bare, me) { return false }
        let accounts = strings(filter["accounts"])
        if !accounts.isEmpty, !accounts.contains(me) { return false }
        if !filter["unread"].isNull, (row.unread > 0 || row.markedUnread) != filter["unread"].boolValue { return false }
        if !filter["muted"].isNull, row.isMuted(at: now) != filter["muted"].boolValue { return false }

        let listed = strings(filter["chats"])
        if listed.contains(bare), pickedOn(filter["chat_accounts"], bare, me) { return true }
        if categoryRuleHits(filter, row: row, account: me) { return true }
        if !listed.isEmpty || !filter["room_categories"].isNull,
           !selectors.contains(where: { hasValue(filter[$0]) }) {
            return false
        }

        let type = chatType(row)
        let domain = domainOf(row.jid)
        if strings(filter["skip_types"]).contains(type) { return false }
        if domainHits(strings(filter["skip_domains"]), domain) { return false }
        let types = strings(filter["types"])
        if !types.isEmpty, !types.contains(type) { return false }
        let domains = strings(filter["domains"])
        if !domains.isEmpty, !domainHits(domains, domain) { return false }
        let kind = filter["kind"].stringValue
        if !kind.isEmpty, row.kind != kind { return false }
        for key in ["bot", "channel"] where hasValue(filter[key]) {
            if row.raw[key].boolValue != filter[key].boolValue { return false }
        }
        let pattern = filter["jid"].stringValue
        if !pattern.isEmpty, !globMatches(pattern, bare) { return false }
        let groups = strings(filter["groups"], lowercased: false)
        if !groups.isEmpty {
            let mine = Set(strings(row.raw["groups"], lowercased: false))
            if !groups.contains(where: mine.contains) { return false }
        }
        return true
    }

    /// a chat as `chats` and `exclude` name it: a room's `?join` taken off, lowercased
    static func chatKey(_ jid: String) -> String {
        ChatEntry.stripJoin(jid).lowercased()
    }

    /// tags.tcl ChatType: secret, rooms (a mux room's channel), channels, groups, bots or people
    static func chatType(_ row: ChatEntry) -> String {
        let kind = row.kind.isEmpty ? "chat" : row.kind
        if kind == "secret" || kind == "mtproto" { return "secret" }
        if !row.raw["mux_room"].stringValue.isEmpty { return "rooms" }
        if kind == "muc" || kind == "mix" { return row.raw["channel"].boolValue ? "channels" : "groups" }
        return row.raw["bot"].boolValue ? "bots" : "people"
    }

    /// tags.tcl DomainOf: the domain of a chat jid, lowercased
    static func domainOf(_ jid: String) -> String {
        var bare = ChatEntry.stripJoin(jid)
        if let slash = bare.firstIndex(of: "/") { bare = String(bare[..<slash]) }
        guard let at = bare.lastIndex(of: "@") else { return bare.lowercased() }
        return String(bare[bare.index(after: at)...]).lowercased()
    }

    /// tags.tcl DomainHits: equal, or under a `*.` one
    static func domainHits(_ list: [String], _ domain: String) -> Bool {
        list.contains { entry in
            guard entry.hasPrefix("*.") else { return entry == domain }
            let base = String(entry.dropFirst(2))
            return domain == base || domain.hasSuffix(".\(base)")
        }
    }

    /// tcl's `string match -nocase` with `*` and `?` as the only wildcards, anchored at both ends
    static func globMatches(_ pattern: String, _ text: String) -> Bool {
        let pattern = Array(pattern.lowercased())
        let text = Array(text.lowercased())
        var pIndex = 0
        var tIndex = 0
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

    /// tags.tcl RuleHits: a mux channel of a rule's room on this account, under one of the rule's headings
    private static func categoryRuleHits(_ filter: JSONValue, row: ChatEntry, account: String) -> Bool {
        let room = normalized(row.raw["mux_room"].stringValue)
        let heading = row.raw["mux_category"].stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !room.isEmpty, !heading.isEmpty else { return false }
        return filter["room_categories"].arrayValue.contains { rule in
            rule["acc"].stringValue == account && rule["room"].stringValue == room
                && rule["categories"].arrayValue.compactMap(\.string).contains(heading)
        }
    }

    /// tags.tcl PickedOn: a chosen or left-out chat holds on every account unless its entry names some
    private static func pickedOn(_ picks: JSONValue, _ bare: String, _ account: String) -> Bool {
        let accounts = picks[bare].arrayValue.compactMap(\.string)
        return accounts.isEmpty || accounts.contains(account)
    }

    private static func hasValue(_ value: JSONValue) -> Bool {
        if let array = value.array { return !array.isEmpty }
        return !value.isNull && value.string != ""
    }

    private static func strings(_ value: JSONValue, lowercased: Bool = true) -> [String] {
        value.arrayValue.compactMap(\.string).map { lowercased ? $0.lowercased() : $0 }
    }

    /// tags.tcl NormJid: the bare jid, lowercased
    private static func normalized(_ jid: String) -> String {
        let trimmed = jid.trimmingCharacters(in: .whitespaces)
        return String(trimmed.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first ?? "").lowercased()
    }
}
