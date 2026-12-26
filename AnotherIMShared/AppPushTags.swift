import Foundation

// MARK: - The push tags

/// The accounts registered at push.another.im's public path (README, "Push"),
/// each under a random tag that comes back in its pushes as `apushTag`: the
/// app writes the file, the notification service extension reads whose push
/// one is. Accounts are keyed in lower case.
struct AppPushTags: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        /// `[A-Za-z0-9_-]`, at most 64: apushd's rule
        let tag: String
        /// the APNs token registered, nil until a registration succeeded
        var node: String?
        var module: String?
        /// the envelope key that registration declared (`AppPushEncryption`), nil for none, as before there was one
        var envelopeKey: String?
        var registeredAt: Date?
    }

    var accounts: [String: Entry] = [:]
    /// Accounts on another domain whose server was seen to list
    /// push.another.im as its own: one sweep that misses it does not move
    /// them to the public path, which has no calls. A server that says it runs
    /// no mod_apush does (`PublicPush.way`); older builds did not ask.
    var own: [String] = []

    func account(tag: String) -> String? {
        guard !tag.isEmpty else { return nil }
        return accounts.first { $0.value.tag == tag }?.key
    }

    /// The account's entry, made with a tag of its own on first use.
    mutating func entry(account: String) -> Entry {
        let key = account.lowercased()
        if let entry = accounts[key] { return entry }
        let entry = Entry(tag: UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased())
        accounts[key] = entry
        return entry
    }

    mutating func forget(account: String) {
        let key = account.lowercased()
        accounts[key] = nil
        own.removeAll { $0 == key }
    }

    static func load() -> AppPushTags {
        guard let url = try? AppSharedPaths.pushTagsURL(),
              let data = try? Data(contentsOf: url),
              let tags = try? JSONDecoder().decode(AppPushTags.self, from: data)
        else {
            return AppPushTags()
        }
        return tags
    }

    func save() throws {
        let url = try AppSharedPaths.pushTagsURL()
        try JSONEncoder().encode(self).write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
        try? AppSharedPaths.excludeFromBackup(url)
    }
}
