import Foundation

/// What a folder shows and leaves out, as its editor changes it: one filter read, changed and written back
/// (anotherim-js workspace-editor-sheet.ts `filter()`). The keys the editor does not show stay as they came.
struct ChatFolderRules: Equatable {
    enum Side {
        case shown, leftOut
    }

    /// One thing a folder can name.
    enum Item: Hashable {
        /// a kind of chat, one of `kinds`
        case kind(String)
        case account(String)
        /// a contact group; shown only, the filter has no key to leave one out
        case group(String)
        case domain(String)
        /// by its chat key, on the accounts it was picked on (none: every account)
        case chat(String)
    }

    static let kinds = ["people", "groups", "rooms", "channels", "bots", "secret"]
    /// how a folder of an older version may choose its chats
    static let olderKeys = ["jid", "kind", "bot", "channel"]

    private(set) var shown: [Item] = []
    private(set) var leftOut: [Item] = []
    private var picks: [Side: [String: [String]]] = [:]
    /// the accounts of the networks, domains and groups picked here, and which of the shown ones are there by them alone
    private var owners: [Item: [String]] = [:]
    private var brought: Set<String> = []
    var leavesMuted = false
    var leavesRead = false
    var leavesOffline = false
    private(set) var base: [String: JSONValue] = [:]

    init(_ filter: JSONValue = .object([:])) {
        base = filter.objectValue
        func items(_ key: String, _ make: (String) -> Item, lowercased: Bool = true) -> [Item] {
            var seen = Set<String>()
            return filter[key].stringArray.map { lowercased ? $0.lowercased() : $0 }.filter { !$0.isEmpty && seen.insert($0).inserted }.map(make)
        }
        shown = items("types", Item.kind) + items("accounts", Item.account) + items("groups", Item.group, lowercased: false)
            + items("domains", Item.domain) + items("chats", Item.chat)
        leftOut = items("skip_types", Item.kind) + items("skip_accounts", Item.account) + items("skip_domains", Item.domain) + items("exclude", Item.chat)
        // `picked_on` is what the two keys were before anotherim-js 0.9
        for (side, key, old) in [(Side.shown, "chat_accounts", "chats"), (.leftOut, "exclude_accounts", "exclude")] {
            let named = filter["picked_on"][old].objectValue.merging(filter[key].objectValue) { $1 }
            picks[side] = Dictionary(named.map { ($0.lowercased(), $1.stringArray.map { $0.lowercased() }) }, uniquingKeysWith: { $1 })
                .filter { !$0.value.isEmpty }
        }
        leavesMuted = !filter["muted"].isNull && !filter["muted"].boolValue
        leavesRead = filter["unread"].boolValue
        leavesOffline = filter["online"].boolValue
    }

    func items(_ side: Side) -> [Item] {
        side == .shown ? shown : leftOut
    }

    /// no rule at all: the folder shows every chat
    var isEmpty: Bool {
        filter.objectValue.allSatisfy { !TackyWorkspaces.ruleKeys.contains($0.key) }
    }

    /// the domain of a folder with no other rule than that one and its accounts
    var onlyDomain: String? {
        let named = shown.filter { if case .account = $0 { false } else { true } }
        guard named.count == 1, case .domain(let domain)? = named.first else { return nil }
        let rules = filter.objectValue.filter { $0.key != "accounts" && TackyWorkspaces.ruleKeys.contains($0.key) && !$0.value.isNull }
        return rules.count == 1 ? domain : nil
    }

    /// what an older version chose chats by, in its own words
    var older: String? {
        let words = olderKeysHeld.map { key in
            if case .string(let word)? = base[key] { "\(key): \(word)" } else { "\(key): \(base[key]?.boolValue == true)" }
        }
        return words.isEmpty ? nil : words.joined(separator: " · ")
    }

    mutating func dropOlder() {
        for key in olderKeysHeld { base[key] = nil }
    }

    /// only muted and only read are among them: the switches say the other way round alone
    private var olderKeysHeld: [String] {
        var keys = Self.olderKeys.filter { base[$0].map { !$0.isNull && $0.string != "" } ?? false }
        if let muted = base["muted"], !muted.isNull, muted.boolValue, !leavesMuted { keys.append("muted") }
        if let unread = base["unread"], !unread.isNull, !unread.boolValue, !leavesRead { keys.append("unread") }
        return keys
    }

    /// whether the side names it, for a chat on this account
    func holds(_ item: Item, on side: Side, account: String = "") -> Bool {
        guard items(side).contains(item) else { return false }
        guard case .chat(let key) = item, let picked = picks[side]?[key] else { return true }
        return account.isEmpty || picked.contains(account)
    }

    /// Put a thing on a side, or take it off; put on one it leaves the other. A shown one that is some accounts' alone
    /// (`owners`) brings them along, and takes them away again.
    mutating func set(_ item: Item, on side: Side, account: String = "", owners: [String] = [], to isOn: Bool) {
        if isOn {
            put(item, on: side, account: account)
            take(item, off: side == .shown ? .leftOut : .shown, account: account)
            if side == .shown {
                if !owners.isEmpty { self.owners[item] = owners }
                bring(owners)
            }
        } else {
            take(item, off: side, account: account)
        }
        if case .account(let name) = item { brought.remove(name) }
        if !shown.contains(item), self.owners.removeValue(forKey: item) != nil { release() }
    }

    private var shownAccounts: [String] {
        shown.compactMap { if case .account(let name) = $0 { name } else { nil } }
    }

    private var chatAccounts: [String] {
        (picks[.shown] ?? [:]).sorted { $0.key < $1.key }.flatMap(\.value)
    }

    /// a folder of some accounts shows no chat of another, one chosen by name neither: its account comes too
    private mutating func bring(_ owners: [String]) {
        guard !(owners.isEmpty && shownAccounts.isEmpty) else { return }
        for name in owners + chatAccounts where !shown.contains(.account(name)) {
            shown.append(.account(name))
            brought.insert(name)
        }
    }

    private mutating func release() {
        let needed = Set(owners.values.flatMap { $0 })
        let isPlain = needed.isEmpty && brought.isSuperset(of: shownAccounts)
        let left = brought.subtracting(needed).subtracting(isPlain ? [] : chatAccounts)
        shown.removeAll { if case .account(let name) = $0 { left.contains(name) } else { false } }
        brought.subtract(left)
    }

    private mutating func put(_ item: Item, on side: Side, account: String) {
        let isNew = !items(side).contains(item)
        if isNew {
            if side == .shown { shown.append(item) } else { leftOut.append(item) }
        }
        guard case .chat(let key) = item, !account.isEmpty else { return }
        let picked = picks[side]?[key]
        if !isNew, picked == nil { return }
        if picked?.contains(account) != true { picks[side, default: [:]][key] = (picked ?? []) + [account] }
    }

    /// a chat picked on several accounts leaves on this one alone; without an account, on all
    private mutating func take(_ item: Item, off side: Side, account: String) {
        if case .chat(let key) = item {
            let left = account.isEmpty ? [] : (picks[side]?[key] ?? []).filter { $0 != account }
            picks[side]?[key] = left.isEmpty ? nil : left
            guard left.isEmpty else { return }
        }
        if side == .shown { shown.removeAll { $0 == item } } else { leftOut.removeAll { $0 == item } }
    }

    /// `company.org` or `*.company.org`, as the filter keeps it; nil for what is no domain
    static func domain(_ typed: String) -> String? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("@") { text.removeFirst() }
        let bare = text.hasPrefix("*.") ? text.dropFirst(2) : text[...]
        guard !bare.isEmpty, !bare.contains(where: { $0.isWhitespace || "@/*".contains($0) }) else { return nil }
        return text
    }

    /// the filter whole
    var filter: JSONValue {
        var out = base
        out["picked_on"] = nil
        func write(_ key: String, _ items: [Item], _ name: (Item) -> String?) {
            let names = items.compactMap(name)
            out[key] = names.isEmpty ? nil : .array(names.map(JSONValue.string))
        }
        func kind(_ item: Item) -> String? { if case .kind(let name) = item { name } else { nil } }
        func account(_ item: Item) -> String? { if case .account(let name) = item { name } else { nil } }
        func domain(_ item: Item) -> String? { if case .domain(let name) = item { name } else { nil } }
        func chat(_ item: Item) -> String? { if case .chat(let name) = item { name } else { nil } }
        write("types", shown, kind)
        write("skip_types", leftOut, kind)
        write("accounts", shown, account)
        write("skip_accounts", leftOut, account)
        write("domains", shown, domain)
        write("skip_domains", leftOut, domain)
        write("chats", shown, chat)
        write("exclude", leftOut, chat)
        write("groups", shown) { if case .group(let name) = $0 { name } else { nil } }
        for (side, key) in [(Side.shown, "chat_accounts"), (.leftOut, "exclude_accounts")] {
            let named = (picks[side] ?? [:]).filter { items(side).contains(.chat($0.key)) }
            out[key] = named.isEmpty ? nil : .object(named.mapValues { .array($0.map(JSONValue.string)) })
        }
        // a flag the other way round is an older version's own and stays
        func flag(_ key: String, _ isOn: Bool, _ value: Bool) {
            if isOn { out[key] = .bool(value) } else if let had = out[key], !had.isNull, had.boolValue == value { out[key] = nil }
        }
        flag("muted", leavesMuted, false)
        flag("unread", leavesRead, true)
        flag("online", leavesOffline, true)
        return .object(out)
    }
}
