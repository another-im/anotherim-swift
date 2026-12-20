import Foundation

// What Settings' privacy page and the account's backup and sessions ask of
// the backend (anotherim-js views/preferences.ts, state/server-history.ts,
// state/backup.ts, state/sessions.ts), in TackyAPI's style: the switches in
// the `setting` table read at once, our XEP-0319 idle time, the archive's
// XEP-0441 preferences, the install's backup, and XEP-0494's clients.

// MARK: - Settings and idle time

extension TackyAPI {
    /// Several settings in one round trip (`setting get_many`, libtacky
    /// 1.2.0), each `""` when never written.
    func settingGetMany(_ keys: [String], acc: String? = nil) async throws -> [String: String] {
        try await backend.call(TackyWire.Setting.getMany(keys: keys, acc: acc))
    }

    /// The account's privacy choices on this device (libtacky 1.4.0):
    /// `values` is what its gates use now, never `""` to resolve.
    func settingPrivacyStatus(_ acc: String) async throws -> TackyTypes.PrivacyStatus {
        try await backend.call(TackyWire.Setting.privacyStatus(acc: acc))
    }

    /// Our XEP-0319 idle time, in microseconds since the epoch, sent with our
    /// presence from now on; 0 says we are in use. A notify: the next
    /// presence carries it whenever it goes, and nothing waits for it.
    func presenceSetIdle(_ acc: String, sinceMicroseconds: Int64) async {
        await backend.tell(TackyWire.Presence.setIdle(acc: acc, since: sinceMicroseconds))
    }
}

// MARK: - mam prefs (XEP-0441)

extension TackyAPI {
    /// The account's archiving preferences; a server that does not let them
    /// be set answers feature-not-implemented, which is the error.
    func mamPrefs(_ acc: String) async throws -> TackyTypes.MamPrefs {
        try await backend.call(TackyWire.Mam.prefs(acc: acc))
    }

    /// Set the archive's default and pass its lists back whole, as `prefs`
    /// answered them: the lists are replaced, never merged.
    func mamSetPrefs(_ acc: String, default value: TackyTypes.MamDefault, always: [String], never: [String]) async throws -> TackyTypes.MamPrefs {
        try await backend.call(TackyWire.Mam.setPrefs(acc: acc, default: value, always: always, never: never))
    }
}

// MARK: - storage export

extension TackyAPI {
    /// Write the install to `path`: sealed under `passphrase` (`.aimbak`),
    /// or a plain XEP-0227 document (`.xml`) with or without the accounts'
    /// passwords. A long history takes a while to write, longer than a
    /// request's usual wait, as an import does.
    func storageExportBackup(path: String, format: TackyTypes.BackupFormat, passphrase: String, passwords: Bool) async throws -> TackyTypes.BackupSummary {
        try await backend.call(
            TackyWire.Storage.export(
                path: path,
                format: format,
                passphrase: format == .sealed ? passphrase : nil,
                passwords: format == .plain && !passwords ? false : nil
            ),
            timeout: .seconds(600)
        )
    }
}

// MARK: - clients (XEP-0494) and this device

extension TackyAPI {
    /// Whether the server lists the account's clients; never an error (a
    /// failed probe, signed out included, is false).
    func clientsSupported(_ acc: String) async throws -> Bool {
        try await backend.call(TackyWire.Clients.supported(acc: acc))
    }

    func clientsList(_ acc: String) async throws -> [TackyTypes.Client] {
        try await backend.call(TackyWire.Clients.list(acc: acc))
    }

    /// End a client's sessions and drop its grant and tokens; one that
    /// signed in with the password cannot be, and the error says so.
    func clientsRevoke(_ acc: String, id: String) async throws {
        _ = try await backend.call(TackyWire.Clients.revoke(acc: acc, id: id))
    }

    /// The full JID the server bound for this session; `""` with no stream.
    func connBoundJID(_ acc: String) async throws -> String {
        try await backend.call(TackyWire.Conn.boundJid(acc: acc))
    }

    /// This device's XEP-0388 user-agent id, which Prosody lists a client by.
    func accountUserAgentID(_ acc: String) async throws -> String {
        try await backend.call(TackyWire.Account.userAgentId(acc: acc))
    }
}
