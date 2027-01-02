import Foundation

/// The roster as the calls last read it, per account, for when it cannot be
/// read: in storage `call` (the main tier closed while the phone is locked
/// or the app away, or not yet opened after a VoIP wake) libtacky serves no
/// `roster`, and applies no `calls_from_strangers` either (HANDBOOK,
/// `setting`: "A client in the call tier applies neither rule"), nor answers
/// `privacy_status`. The rule is then the app's, from this copy: who is a
/// contact, the name to ring with, and whether the account lets a stranger
/// ring as its `privacy_status` last said. Kept as the mute mirror is, a file of the app's own beside the
/// store, readable after the first unlock since boot, as a call on the lock
/// screen needs it; the extension never reads it.
struct CallerMirror: Codable, Equatable, Sendable {
    /// account → contact → the roster's name ('' for none), all bare and
    /// lowercased.
    var accounts: [String: [String: String]] = [:]
    /// account → a contact the roster leaves unnamed → the nick the chats show for them ('' for none), lowercased;
    /// one never asked about is not here
    var nicks: [String: [String: String]] = [:]
    /// account → `calls_from_strangers` as last read, lowercased; an account
    /// never read is not here
    var callsFromStrangers: [String: Bool] = [:]

    /// Every roster item of an account, as `roster get` answered.
    mutating func set(account: String, rows: [RosterItem]) {
        var contacts: [String: String] = [:]
        for row in rows {
            contacts[row.jid.lowercased()] = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        accounts[account.lowercased()] = contacts
        nicks[account.lowercased()] = nicks[account.lowercased()]?.filter { contacts[$0.key]?.isEmpty == true }
    }

    /// The contacts of an account with no name in the roster.
    func unnamed(account: String) -> [String] {
        accounts[account.lowercased(), default: [:]].filter(\.value.isEmpty).keys.sorted()
    }

    mutating func remove(account: String) {
        accounts[account.lowercased()] = nil
        nicks[account.lowercased()] = nil
        callsFromStrangers[account.lowercased()] = nil
    }

    /// Whether a stranger may ring `account`; with no account named, only
    /// where every account lets one. An account never read may not.
    func letsStrangersRing(account: String) -> Bool {
        guard !account.isEmpty else { return !callsFromStrangers.isEmpty && callsFromStrangers.values.allSatisfy(\.self) }
        return callsFromStrangers[account.lowercased()] ?? false
    }

    /// Whether `peer` is a roster item of `account` (of any account when
    /// `account` is empty, as a push may leave it); nil when the roster of
    /// that account was never read, so nothing can be said.
    func isKnown(_ peer: String, account: String) -> Bool? {
        let jid = peer.lowercased()
        if account.isEmpty {
            guard !accounts.isEmpty else { return nil }
            return accounts.values.contains { $0[jid] != nil }
        }
        guard let contacts = accounts[account.lowercased()] else { return nil }
        return contacts[jid] != nil
    }

    /// The roster's name, else the nick; nil for neither or a stranger.
    func name(_ peer: String, account: String) -> String? {
        let (account, peer) = (account.lowercased(), peer.lowercased())
        return [accounts[account]?[peer], nicks[account]?[peer]].compactMap(\.self).first { !$0.isEmpty }
    }

    // MARK: - The file

    init() {}

    /// a file from before the stranger rule or the nicks were kept has none
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accounts = try container.decode([String: [String: String]].self, forKey: .accounts)
        nicks = try container.decodeIfPresent([String: [String: String]].self, forKey: .nicks) ?? [:]
        callsFromStrangers = try container.decodeIfPresent([String: Bool].self, forKey: .callsFromStrangers) ?? [:]
    }

    static func defaultURL() -> URL? {
        try? AppSharedPaths.privateApplicationSupportURL()
            .appendingPathComponent("anotherim", isDirectory: true)
            .appendingPathComponent("callers.json")
    }

    static func load(from url: URL?) -> CallerMirror {
        guard let url, let data = try? Data(contentsOf: url),
              let mirror = try? JSONDecoder().decode(CallerMirror.self, from: data)
        else { return CallerMirror() }
        return mirror
    }

    func save(to url: URL?) throws {
        guard let url else { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        try? AppSharedPaths.excludeFromBackup(url)
    }
}
