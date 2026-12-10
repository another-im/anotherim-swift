import Foundation

/// The roster as the calls last read it, per account, for when it cannot be
/// read: in storage `call` (the main tier closed while the phone is locked
/// or the app away, or not yet opened after a VoIP wake) libtacky serves no
/// `roster`, and applies no `calls_from_strangers` either (HANDBOOK,
/// `setting`: "A client in the call tier applies neither rule"). The rule is
/// then the app's, from this copy: who is a contact, and the name to ring
/// with. Kept as the mute mirror is, a file of the app's own beside the
/// store, readable after the first unlock since boot, as a call on the lock
/// screen needs it; the extension never reads it.
struct CallerMirror: Codable, Equatable, Sendable {
    /// account → contact → the roster's name ('' for none), all bare and
    /// lowercased.
    var accounts: [String: [String: String]] = [:]

    /// Every roster item of an account, as `roster get` answered.
    mutating func set(account: String, rows: [RosterItem]) {
        var contacts: [String: String] = [:]
        for row in rows {
            contacts[row.jid.lowercased()] = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        accounts[account.lowercased()] = contacts
    }

    mutating func remove(account: String) {
        accounts[account.lowercased()] = nil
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

    /// The roster's name, nil for none or a stranger.
    func name(_ peer: String, account: String) -> String? {
        guard let name = accounts[account.lowercased()]?[peer.lowercased()], !name.isEmpty else { return nil }
        return name
    }

    // MARK: - The file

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
