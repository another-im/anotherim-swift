import Foundation

/// A typed face on the JSON protocol: one method per backend method, named
/// as anotherim-web's `protocol/api.ts` names it, sending the frames byte
/// for byte as the Qt client does (`another-tacky/tests/taco/qt_surface.tcl`)
/// plus the ones the iOS port added (porting guide §O).
///
/// Two rules of README.md §4.5 are encoded here rather than left to callers:
/// the account key is **`acc`**, never `jid`; and everything under `message`
/// keys the conversation as **`chat`**. A notify returns nothing and nothing
/// is awaited; a request answers or throws `TackyError`.
///
/// Every frame is built by the builders generated from
/// `api/tacky.schema.json` (Generated/TackyWire.swift): `backend.request` /
/// `backend.notify` take the frame, and `backend.tell` sends a method the
/// schema says answers as a notify, dropping the reply, where this app never
/// waited for one. A method not in the schema has no builder.
///
/// Every request this file sends is recorded in
/// `another-tacky/tests/taco/ios_surface.tcl` (derived by
/// `tools/ios-surface.py`), and `test_ios_surface.tcl` drives each one
/// against a taco with no connection and demands an answer: an unanswered
/// request hangs a screen with nothing logged.
struct TackyAPI: Sendable {
    let backend: TackyBackend
    /// The account's sync store as this device holds it (TackySync.swift):
    /// the drafts, pins and workspaces libtacky 1.3 left to the host.
    let sync: TackySyncCache

    init(backend: TackyBackend, sync: TackySyncCache = TackySyncCache()) {
        self.backend = backend
        self.sync = sync
    }
}

// MARK: - Accounts

extension TackyAPI {
    func accountList(enabledOnly: Bool = false) async throws -> [String] {
        // `enabled` must be the integer 1, not JSON true: the filter is
        // `WHERE enabled=$v` on an INTEGER column.
        try await backend.request(TackyWire.Account.list(enabled: enabledOnly ? 1 : nil)).stringArray
    }

    func accountGet(_ acc: String) async throws -> AccountInfo {
        AccountInfo(try await backend.request(TackyWire.Account.get(acc: acc)))
    }

    func accountExists(_ acc: String) async throws -> Bool {
        try await backend.request(TackyWire.Account.exists(acc: acc)).boolValue
    }

    /// A notify: a bad password is reported later as `conn AuthError`.
    func accountAdd(
        _ acc: String,
        password: String? = nil,
        host: String? = nil,
        port: Int? = nil,
        tls: String? = nil,
        websocketURL: String? = nil
    ) async {
        await backend.notify(TackyWire.Account.add(acc: acc, host: host, password: password, port: port.map { JSONValue.number(Double($0)) }, tls: tls, websocketUrl: websocketURL))
    }

    /// Change stored settings of an existing account; `""` clears a column.
    func accountSet(_ acc: String, password: String? = nil, websocketURL: String? = nil, host: String? = nil, port: String? = nil, tls: String? = nil) async {
        await backend.notify(TackyWire.Account.set(acc: acc, host: host, password: password, port: port.map(JSONValue.string), tls: tls, websocketUrl: websocketURL))
    }

    func accountEnable(_ acc: String) async {
        await backend.notify(TackyWire.Account.enable(acc: acc))
    }

    func accountDisable(_ acc: String) async {
        await backend.notify(TackyWire.Account.disable(acc: acc))
    }

    func accountRemove(_ acc: String) async {
        await backend.notify(TackyWire.Account.remove(acc: acc))
    }

    /// XEP-0077 change at the server. A request, so the outcome comes back.
    func accountChangePassword(_ acc: String, password: String) async throws {
        _ = try await backend.request(TackyWire.Account.changePassword(acc: acc, password: password))
    }

    /// XEP-0077 `<remove/>` at the server; then `accountRemove`.
    func accountUnregister(_ acc: String) async throws {
        _ = try await backend.request(TackyWire.Account.unregister(acc: acc))
    }

    /// A token another device can sign in with (XEP-0484 FAST): the reply
    /// takes as long as a connect and its `uri` is what the QR code shows.
    func accountLinkDevice(_ acc: String) async throws -> DeviceLink {
        DeviceLink(try await backend.request(TackyWire.Account.linkDevice(acc: acc)))
    }

    /// The other side: add the account an `xmpp:…?login` URI names; answers
    /// the bare JID, which the caller then enables.
    func accountAddFromUri(_ uri: String) async throws -> String {
        try await backend.request(TackyWire.Account.addFromUri(uri: uri)).stringValue
    }

    /// The provider's own sign-in page for this address (XEP-0493 OAuth, or
    /// ejabberd's page), as anotherim-js asks it (`state/oauth-signin.ts`):
    /// client `anotherim`, named another.im. The answer's `url` is the page;
    /// `redirect` is where it comes back to.
    func accountOAuthBegin(_ acc: String, redirect: String) async throws -> TackyTypes.OAuthBegin {
        try await backend.call(TackyWire.Account.oauthBegin(acc: acc, clientId: "anotherim", clientName: "another.im", redirectUri: redirect))
    }

    /// The page came back to `url`: libtacky checks it, trades it for the
    /// account's tokens and adds and enables the account; answers its JID.
    func accountOAuthFinish(_ acc: String, url: String) async throws -> String {
        try await backend.request(TackyWire.Account.oauthFinish(acc: acc, url: url)).stringValue
    }

    /// What the account's server is and does, and what we advertise: the
    /// connection's terms, disco#info, the XEP checklist, upload and push.
    func accountServerInfo(_ acc: String) async throws -> TackyTypes.ServerInfo {
        try await backend.call(TackyWire.Account.serverInfo(acc: acc))
    }

    /// Turn the account's XML console on or off: while on, every top-level
    /// element sent or received comes as `account XmlConsole`.
    func accountXmlConsole(_ acc: String, enabled: Bool) async throws -> TackyTypes.XmlConsoleState {
        try await backend.call(TackyWire.Account.xmlConsole(acc: acc, enabled: enabled))
    }

    // Certificates that do not verify (libtacky's account.tcl, CERTPIN):
    // what the account holds, and the user's two answers to an
    // `account CertificateUntrusted`. Either answer reconnects an enabled
    // account; the backend does that.

    /// The pins and exceptions of the account, one entry per host.
    func accountCertificates(_ acc: String) async throws -> [TackyTypes.CertificateTrust] {
        try await backend.request(TackyWire.Account.certificates(acc: acc)).arrayValue.map(TackyTypes.CertificateTrust.init(fromWire:))
    }

    /// Pin exactly this certificate (its SHA-256, as the event gave it) for the host.
    func accountTrustCertificate(_ acc: String, host: String, sha256: String) async throws {
        _ = try await backend.request(TackyWire.Account.trustCertificate(acc: acc, host: host, sha256: sha256))
    }

    /// Accept this certificate (and no other) on the host for seven days; answers the end (seconds since the epoch).
    func accountIgnoreCertificateErrors(_ acc: String, host: String, sha256: String) async throws -> Int64 {
        try await backend.request(TackyWire.Account.ignoreCertificateErrors(acc: acc, host: host, sha256: sha256)).int64Value
    }

    /// Forget the pin and the exception for the host.
    func accountUntrustCertificate(_ acc: String, host: String) async throws {
        _ = try await backend.request(TackyWire.Account.untrustCertificate(acc: acc, host: host))
    }

    // The app's own list, for the requests of no account (the sign-in
    // broker, the directory lookup): `setting CertificateUntrusted`'s answers.
    // Nothing is retried; the user repeats what they were doing.

    /// The app's pins and exceptions, one entry per host.
    func settingCertificates() async throws -> [TackyTypes.CertificateTrust] {
        try await backend.request(TackyWire.Setting.certificates()).arrayValue.map(TackyTypes.CertificateTrust.init(fromWire:))
    }

    /// Pin exactly this certificate for the host, app-wide.
    func settingTrustCertificate(host: String, sha256: String) async throws {
        _ = try await backend.request(TackyWire.Setting.trustCertificate(host: host, sha256: sha256))
    }

    /// Accept this certificate (and no other) on the host for seven days, app-wide; answers the end.
    func settingIgnoreCertificateErrors(host: String, sha256: String) async throws -> Int64 {
        try await backend.request(TackyWire.Setting.ignoreCertificateErrors(host: host, sha256: sha256)).int64Value
    }

    /// Forget the app's pin and exception for the host.
    func settingUntrustCertificate(host: String) async throws {
        _ = try await backend.request(TackyWire.Setting.untrustCertificate(host: host))
    }
}

// MARK: - HTTP (TRANSFER.md §10)

// The app makes no HTTP request of its own: an attachment's PUT and GET and
// the sign-in broker's token exchange are the backend's (lib/tackyhttp over
// rustls, with the account's certificate answers or the app's), through
// `TackyTransfers` for the attachments and `httpRequest` for the broker.

extension TackyAPI {
    /// An upload or a download is bounded by the backend (its stall watch, a
    /// `timeoutMs`, `http cancel`), so the request's own clock is a day: a
    /// large file on a slow link is not a backend that stopped answering.
    static let transferTimeout: Duration = .seconds(24 * 3600)

    /// PUT (or POST) the file at `path` to `url`; any completed exchange answers, with its status.
    func httpUpload(
        id: String,
        url: String,
        path: String,
        headers: [String: String],
        contentType: String,
        acc: String?
    ) async throws -> TackyTypes.HttpUploadReply {
        try await backend.call(
            TackyWire.Http.upload(id: id, url: url, acc: acc, headers: headers, path: path, type: contentType),
            timeout: Self.transferTimeout
        )
    }

    /// GET `url` into the file at `path`; `maxBytes` 0 is no cap, `automatic`
    /// keeps the URL and its redirects within the account's domain.
    func httpDownload(
        id: String,
        url: String,
        path: String,
        maxBytes: Int64,
        acc: String?,
        automatic: Bool,
        from: String? = nil,
        sticker: Bool = false
    ) async throws -> TackyTypes.HttpDownloadReply {
        let automatic = automatic && acc != nil
        return try await backend.call(
            TackyWire.Http.download(
                id: id,
                url: url,
                acc: acc,
                auto: automatic ? true : nil,
                from: automatic ? from : nil,
                maxBytes: maxBytes > 0 ? Int(maxBytes) : nil,
                path: path,
                sticker: automatic && sticker ? true : nil
            ),
            timeout: Self.transferTimeout
        )
    }

    /// One exchange with a text body (the broker's token), answered with any status.
    func httpRequest(
        method: String,
        url: String,
        body: String? = nil,
        contentType: String? = nil,
        headers: [String: String]? = nil,
        timeoutMilliseconds: Int? = nil
    ) async throws -> TackyTypes.HttpRequestReply {
        try await backend.call(TackyWire.Http.request(
            method: method,
            url: url,
            body: body,
            headers: headers,
            timeoutMs: timeoutMilliseconds,
            type: contentType
        ))
    }

    /// Stop the transfer named `id`: its request fails with `cancelled`.
    func httpCancel(_ id: String) async {
        await backend.notify(TackyWire.Http.cancel(id: id))
    }
}

// MARK: - Connection lifecycle

extension TackyAPI {
    /// Ask the session to repeat its last `State` or `ConnError` event.
    func connPull(_ acc: String, event: String = "State") async {
        await backend.notify(TackyWire.Conn.pull(acc: acc, event: event))
    }

    /// Drop the socket without a footer so the server keeps the session
    /// (XEP-0198 hibernation); every live account when `acc` is nil.
    func connSuspend(_ acc: String? = nil) async {
        await backend.notify(TackyWire.Conn.suspend(acc: acc))
    }

    func connResume(_ acc: String? = nil) async {
        await backend.notify(TackyWire.Conn.resume(acc: acc))
    }

    /// XEP-0352: `active` false a moment before going to the background.
    func connSetActive(_ active: Bool, acc: String? = nil) async {
        await backend.notify(TackyWire.Conn.setActive(active: active, acc: acc))
    }

    /// A reconnect that is waiting out its backoff dials now; a live
    /// connection is probed with an `<r/>`.
    func connNetworkChanged(_ acc: String? = nil) async {
        await backend.notify(TackyWire.Conn.networkChanged(acc: acc))
    }

    /// Whether the host has a network at all (LIVENESS.md §9). Without an
    /// account it reaches every session and is remembered for those built
    /// later; told there is none, a session that would be reconnecting is
    /// `offline` instead and dials the moment it is told the network is back.
    func connSetOnline(_ online: Bool, acc: String? = nil) async {
        await backend.notify(TackyWire.Conn.setOnline(online: online, acc: acc))
    }
}

// MARK: - Storage

extension TackyAPI {
    func storageStatus() async throws -> StorageStatus {
        StorageStatus(wire: try await backend.request(TackyWire.Storage.status()).stringValue)
    }

    func storageLockInfo(timeout: Duration = TackyBackend.defaultTimeout) async throws -> StorageLockInfo {
        // `info` on the wire (storage.tcl routes it to lock_info, a name snit
        // keeps for itself); only `storage/info` has a reply schema, and any
        // other spelling brings the dict back as one JSON string.
        StorageLockInfo(try await backend.request(TackyWire.Storage.info(), timeout: timeout))
    }

    /// Open a locked store with the PIN slot; `deviceKey` (32 bytes, K1) when
    /// the slot was bound to the device. On a split store (libtacky 1.0.4)
    /// `mainDeviceKey` is K2 as bound into the main tier's PIN slot and
    /// `mainKey` K2 for its device slot; without either the request opens
    /// the call tier only (`call`), and from `call` it opens the main tier.
    /// Both are ignored by an unsplit store. Rejects with the backend's
    /// words; "incorrect pin" after a split unlock from `locked` leaves the
    /// store in `call`.
    func storageUnlock(pin: String, deviceKey: Data?, mainDeviceKey: Data? = nil, mainKey: Data? = nil) async throws {
        _ = try await backend.request(TackyWire.Storage.unlock(
            deviceKey: deviceKey,
            mainDeviceKey: mainDeviceKey,
            mainKey: mainKey,
            pin: pin
        ))
    }

    func storageUnlock(passphrase: String) async throws {
        _ = try await backend.request(TackyWire.Storage.unlock(passphrase: passphrase))
    }

    /// Open the store with the device slot (K1, `key`), and on a split store
    /// the main tier's device slot with K2 (`mainKey`). K1 alone is a
    /// background wake's: `call` on a split store. From `call` the call tier
    /// is not asked again, so K2 alone is enough.
    func storageUnlock(deviceKey: Data?, mainKey: Data? = nil) async throws {
        _ = try await backend.request(TackyWire.Storage.unlock(key: deviceKey, mainKey: mainKey))
    }

    /// Split an unlocked, unsplit store into the call tier (accounts.db, its
    /// key unchanged) and the main tier (every per-account store re-encrypted
    /// under a new key, keyring `data.keys`), with a main slot for each
    /// secret given: `pin` (checked against the call tier, with `deviceKey`
    /// when its PIN slot is bound) bound to `mainDeviceKey`, `mainKey` for
    /// the device slot, `passphrase`. A staged migration: it takes as long
    /// as re-writing every account's history.
    func storageSplit(
        pin: String? = nil,
        deviceKey: Data? = nil,
        mainKey: Data? = nil,
        mainDeviceKey: Data? = nil,
        passphrase: String? = nil
    ) async throws {
        _ = try await backend.request(TackyWire.Storage.split(
            deviceKey: deviceKey,
            mainDeviceKey: mainDeviceKey,
            mainKey: mainKey,
            passphrase: passphrase,
            pin: pin
        ))
    }

    /// Add the main tier's passphrase slot on a split store whose passphrase
    /// opens the call tier but not yet the main one.
    func storageSetPassphrase(_ passphrase: String) async throws {
        _ = try await backend.request(TackyWire.Storage.setPassphrase(passphrase: passphrase))
    }

    /// Encrypt a plaintext store now, under this passphrase (the first
    /// secret; a PIN is added with `storageSetPin`).
    func storageEncrypt(passphrase: String) async throws {
        _ = try await backend.request(TackyWire.Storage.encrypt(passphrase: passphrase))
    }

    /// Encrypt a plaintext store with the device key (K1) as its first and
    /// only slot: no passphrase or PIN at all, the 32 bytes kept in the
    /// Keychain (`AppDeviceKey`). Losing them loses the data.
    func storageEncrypt(deviceKey: Data) async throws {
        _ = try await backend.request(TackyWire.Storage.encrypt(key: deviceKey))
    }

    /// Encrypt a plaintext store with a PIN as its first (and only) slot; a
    /// device key is bound to it afterwards with `storageSetPin`.
    func storageEncrypt(pin: String) async throws {
        _ = try await backend.request(TackyWire.Storage.encrypt(pin: pin))
    }

    /// Add or replace the PIN slot, two-factor with 32 host-held bytes (K1);
    /// on a split store the main tier's too, bound to `mainDeviceKey` (K2).
    func storageSetPin(_ pin: String, deviceKey: Data?, mainDeviceKey: Data? = nil) async throws {
        _ = try await backend.request(TackyWire.Storage.setPin(pin: pin, deviceKey: deviceKey, mainDeviceKey: mainDeviceKey))
    }

    /// Close the main tier and keep the call tier (`unlocked` to `call` on a
    /// split store): the messages' stores shut and K2 leaves libtacky's
    /// memory. Held back while a call or a transfer is on, then done by
    /// itself unless `cancel` asks it not to be.
    @discardableResult
    func storageCloseMain(cancel: Bool = false) async throws -> TackyTypes.StorageCloseMainReply {
        try await backend.call(TackyWire.Storage.closeMain(cancel: cancel ? true : nil))
    }

    func storageClearPin() async throws {
        _ = try await backend.request(TackyWire.Storage.clearPin())
    }

    /// The device slot (K1); a split store needs `mainKey` (K2) for the
    /// main tier's device slot beside it.
    func storageSetDeviceKey(_ key: Data, mainKey: Data? = nil) async throws {
        _ = try await backend.request(TackyWire.Storage.setDeviceKey(key: key, mainKey: mainKey))
    }

    func storageClearDeviceKey() async throws {
        _ = try await backend.request(TackyWire.Storage.clearDeviceKey())
    }

    func storageSetAutolock(seconds: Int) async throws {
        _ = try await backend.request(TackyWire.Storage.setAutolock(seconds: seconds))
    }

    func storageLock() async throws {
        _ = try await backend.request(TackyWire.Storage.lock())
    }

    func storageRequestEncrypt() async throws {
        _ = try await backend.request(TackyWire.Storage.requestEncrypt())
    }

    func storageRequestDecrypt() async throws {
        _ = try await backend.request(TackyWire.Storage.requestDecrypt())
    }

    func storageCancelPending() async throws {
        _ = try await backend.request(TackyWire.Storage.cancelPending())
    }

    /// Destroy the whole store and every key that opened it, locked or not:
    /// the "forgot the PIN" way out, after which the backend has a fresh,
    /// empty store (`storage <Destroyed>`).
    func storageDestroy() async throws {
        _ = try await backend.request(TackyWire.Storage.destroy())
    }

    func storageDecrypt() async throws {
        _ = try await backend.request(TackyWire.Storage.decrypt())
    }

    /// Write the install as a XEP-0227 document (`sealed` `.aimbak` under
    /// `passphrase`, or `plain` `.xml`).
    func storageExport(path: String, passphrase: String, format: String = "sealed", passwords: Bool = true) async throws -> JSONValue {
        try await backend.request(TackyWire.Storage.export(
            path: path,
            format: TackyTypes.BackupFormat(wire: format),
            passphrase: format == "sealed" ? passphrase : nil,
            passwords: passwords ? nil : false
        ))
    }

    func storageInspectBackup(path: String) async throws -> JSONValue {
        try await backend.request(TackyWire.Storage.inspectBackup(path: path))
    }

    /// Restore a backup onto a fresh, plaintext store with no accounts; the
    /// passphrase opens a sealed file and becomes the restored store's first
    /// slot either way, and the store is unlocked after it. A large history
    /// takes a while to unseal and write, longer than a request's usual wait.
    func storageImport(path: String, passphrase: String, pin: String = "") async throws -> JSONValue {
        try await backend.request(
            TackyWire.Storage.import(passphrase: passphrase, path: path, pin: pin.isEmpty ? nil : pin),
            timeout: .seconds(600)
        )
    }
}

// MARK: - Muting, drafts and blocking (NOTIFY.md §2-§4)

extension TackyAPI {
    /// Quiet a chat until `until`: `never`, or seconds from now.
    /// `mentions`, for a room: whether its mentions still alert meanwhile.
    func chatMute(_ acc: String, jid: String, untilSeconds: Int?, mentions: Bool? = nil) async {
        await backend.tell(TackyWire.Chats.mute(
            acc: acc,
            jid: jid,
            mentions: mentions,
            until: untilSeconds.map { JSONValue.number(Double($0)) } ?? JSONValue.string("never")
        ))
    }

    func chatUnmute(_ acc: String, jid: String) async {
        await backend.tell(TackyWire.Chats.unmute(acc: acc, jid: jid))
    }

    /// The chat is on screen: while the app is active it is looked at, and never alerts (ChatLooking).
    func chatsShow(_ acc: String, jid: String) async {
        await backend.tell(TackyWire.Chats.show(acc: acc, jid: jid))
    }

    /// The chat is off screen: its messages alert again.
    func chatsHide(_ acc: String, jid: String) async {
        await backend.tell(TackyWire.Chats.hide(acc: acc, jid: jid))
    }

    /// Set a chat's mute outright (`notify set`); synced to our other devices.
    /// `quiet`: every message with no sound unless it mentions us (libtacky 1.3).
    func notifySet(_ acc: String, chat: String, muted: Bool, quiet: Bool? = nil) async {
        await backend.tell(TackyWire.Notify.set(acc: acc, chat: chat, muted: muted ? "1" : "0", quiet: quiet))
    }

    /// Keep the chat's draft for the other devices (the sync store's
    /// `draft/<chat>`, libtacky 1.3); an empty text deletes it. A secret
    /// chat's never goes to the store, which every device of the account reads.
    func chatDraft(_ acc: String, jid: String, text: String) async {
        guard !sync.isSecret(acc, chat: jid) else { return }
        // Never waits for the store's first read: a delete of an absent key
        // does nothing (sync-0.md), so an unread copy only costs a frame.
        let key = Self.draftPrefix + jid
        do {
            if text.isEmpty {
                guard sync.value(acc, key) != nil || !sync.isLoaded(acc) else { return }
                try await syncDelete(acc, key: key)
            } else {
                // DraftSync writes only words that changed; the copy here
                // may lag a send's delete, so it is not asked.
                try await syncSet(acc, key: key, value: JSONValue.object(["text": .string(text)]).serialized())
            }
        } catch {
            // As 1.2's notify: a refused write (the store full, locked) is not the composer's to say.
        }
    }

    /// `{jid: (text, stamp)}`: every draft the store holds for the account.
    func chatDrafts(_ acc: String) async throws -> [String: (text: String, stamp: String)] {
        await syncEnsureLoaded(acc)
        var out: [String: (String, String)] = [:]
        for (key, value) in sync.entries(acc, prefix: Self.draftPrefix) {
            let jid = String(key.dropFirst(Self.draftPrefix.count))
            let text = Self.draftText(value.value)
            guard !text.isEmpty, !sync.isSecret(acc, chat: jid) else { continue }
            out[jid] = (text, String(value.ts))
        }
        return out
    }

    func blockingSupported(_ acc: String) async throws -> Bool {
        try await backend.request(TackyWire.Blocking.supported(acc: acc)).boolValue
    }

    func blockingList(_ acc: String) async throws -> [String] {
        try await backend.request(TackyWire.Blocking.list(acc: acc)).stringArray
    }

    /// Requests: blocking.tcl answers when the server has (XEP-0191), so a
    /// refusal reaches the screen, as the FFI app's operation results did.
    func block(_ acc: String, jids: [String]) async throws {
        _ = try await backend.request(TackyWire.Blocking.block(acc: acc, jid: jids))
    }

    func unblock(_ acc: String, jids: [String]) async throws {
        _ = try await backend.request(TackyWire.Blocking.unblock(acc: acc, jid: jids))
    }

    func unblockAll(_ acc: String) async throws {
        _ = try await backend.request(TackyWire.Blocking.unblockAll(acc: acc))
    }

    /// `blocking report` (XEP-0377): the JID is blocked and, where the
    /// server reads reports, reported with the reason, the user's words and
    /// the server ids of the messages it is about; no ids and no words are
    /// keys left out. A refused block throws, as `block` does.
    func report(_ acc: String, jid: String, reason: TackyTypes.ReportReason, ids: [String] = [], text: String? = nil) async throws -> ReportOutcome {
        let answer = try await backend.call(TackyWire.Blocking.report(
            acc: acc,
            jid: jid,
            reason: reason,
            ids: ids.isEmpty ? nil : ids,
            text: text?.isEmpty == false ? text : nil
        ))
        return ReportOutcome(answer: answer)
    }
}

extension TackyAPI {
    /// Whether the server blocks and reads spam reports: XEP-0377 stands on XEP-0191, whose request carries them.
    func canReport(_ acc: String) async -> Bool {
        guard (try? await blockingSupported(acc)) == true else { return false }
        return (try? await capsServerFeatures(acc))?.contains(Self.reportingFeature) == true
    }

    static let reportingFeature = "urn:xmpp:reporting:1"
}

/// What `blocking report` answered: the report went with the block, or the
/// server does not read reports and the JID was blocked alone.
enum ReportOutcome: Equatable, Sendable {
    case reported
    case blockedOnly

    init(answer: String) {
        self = answer == "reported" ? .reported : .blockedOnly
    }
}

// MARK: - Chats and history

extension TackyAPI {
    func chatList(_ acc: String) async throws -> [ChatEntry] {
        try await chatListRead(acc).rows
    }

    /// `chatlist get`, shared by whoever asks for the same account while it
    /// is out (web's `api.ts` `chatList`): the list, a chat screen and the
    /// pin mirror each read it on a `chatlist Changed`, and a connect brings
    /// several of those. `read` names the answer: two equal ones are one.
    func chatListRead(_ acc: String) async throws -> (read: Int, rows: [ChatEntry]) {
        let frame = TackyWire.Chatlist.get(acc: acc)
        let answer = try await backend.exchange(frame.module, frame.method, frame.args, sharedAs: "chatlist get \(acc)")
        // The drafts the copy holds now; one read later is told as
        // `draftStored` per chat (XMPPRuntime+Sync), never waited for here.
        return (answer.token, answer.reply.arrayValue.map { withStoredDraft(acc, ChatEntry($0)) })
    }

    /// Mark a chat unread, or take the mark away (libtacky 1.2.5): the row
    /// comes again with `marked_unread`. Reading the chat takes it away by itself.
    func chatlistMarkUnread(_ acc: String, jid: String, on: Bool) async throws {
        _ = try await backend.request(TackyWire.Chatlist.markUnread(acc: acc, jid: jid, on: on))
    }

    func chatPin(_ acc: String, jid: String) async {
        await backend.tell(TackyWire.Chatlist.pin(acc: acc, jid: jid))
    }

    func chatUnpin(_ acc: String, jid: String) async {
        await backend.tell(TackyWire.Chatlist.unpin(acc: acc, jid: jid))
    }

    /// One window of a chat's history, oldest first. `tag` names the request
    /// for `messageCancel`; the chat screen uses `<chat>/<dir>`.
    func messageHistory(
        _ acc: String,
        chat: String,
        limit: Int = 50,
        tag: String,
        before: Int64? = nil,
        after: Int64? = nil
    ) async throws -> [TackyMessage] {
        try await backend.request(TackyWire.Message.history(acc: acc, chat: chat, after: after, before: before, limit: limit, tag: tag)).arrayValue.map(TackyMessage.init)
    }

    func messageGoto(_ acc: String, chat: String, date: Int64, limit: Int = 50, tag: String, source: String = "local") async throws -> GotoResult {
        GotoResult(try await backend.request(TackyWire.Message.goto(acc: acc, chat: chat, date: date, limit: limit, source: source, tag: tag)))
    }

    func messageGotoReply(_ acc: String, chat: String, replyID: String, replyTo: String, limit: Int = 50, tag: String) async throws -> GotoResult {
        GotoResult(try await backend.request(TackyWire.Message.gotoReply(acc: acc, chat: chat, replyId: replyID, limit: limit, replyTo: replyTo, tag: tag)))
    }

    func messageSearch(_ acc: String, chat: String?, query: String, limit: Int = 30, tag: String, source: String = "local", before: Int64? = nil, beforeChatJID: String? = nil) async throws -> SearchPage {
        SearchPage(try await backend.request(TackyWire.Message.search(acc: acc, query: query, before: before, beforeChatJid: beforeChatJID, chat: chat, limit: limit, source: source, tag: tag)))
    }

    /// Drop a pending history/goto/search callback by its tag.
    func messageCancel(_ acc: String, tag: String) async {
        await backend.notify(TackyWire.Message.cancel(acc: acc, tag: tag))
    }

    func messageRawXML(_ acc: String, chat: String, id: String) async throws -> String {
        try await backend.request(TackyWire.Message.rawXml(acc: acc, chat: chat, id: id)).stringValue
    }

    /// A request: it answers the stored row's timestamp, the key its
    /// `message New` carries, once the row is stored and the stanza written;
    /// delivery is reported later as `message Status`. A send refused before
    /// anything is stored (a mention out of the body) throws the backend's
    /// words. `replyTo` makes it a XEP-0461 reply, the body stays unquoted.
    /// `mentions`: XEP-0372 references into `body`, code-point offsets (`RoomMentions`); left out when empty.
    @discardableResult
    /// `silent`: the recipient's client announces it with no sound (urn:tacky:silent:0, libtacky 1.1.4).
    func messageSend(_ acc: String, chat: String, body: String, replyToID: String? = nil, mentions: [TackyTypes.Mention] = [], silent: Bool = false) async throws -> Int64 {
        let stamp = try await backend.call(TackyWire.Message.send(acc: acc, body: body, chat: chat, mentions: mentions.isEmpty ? nil : mentions, replyToId: replyToID, silent: silent ? true : nil))
        await clearDraftAfterSend(acc, chat: chat)
        return stamp
    }

    /// Since libtacky 1.3 a send no longer clears the chat's draft: the
    /// host deletes it (anotherim-js draft-sync.ts `#onSent`).
    func clearDraftAfterSend(_ acc: String, chat: String) async {
        guard sync.value(acc, Self.draftPrefix + chat) != nil else { return }
        try? await syncDelete(acc, key: Self.draftPrefix + chat)
    }

    /// a request: a correction that cannot go is an error, thrown in the backend's words
    func messageEdit(_ acc: String, chat: String, id: String, body: String) async throws {
        _ = try await backend.call(TackyWire.Message.edit(acc: acc, body: body, chat: chat, id: id))
    }

    /// Set, change or remove (`""`) the caption of one of our media rows
    /// (libtacky 1.1.5); the row comes again as `message Edited`. A request,
    /// so a refusal is thrown in the backend's words.
    func messageSetCaption(_ acc: String, chat: String, id: String, caption: String) async throws {
        _ = try await backend.request(TackyWire.Message.setCaption(acc: acc, caption: caption, chat: chat, id: id))
    }

    /// The earlier forms of a message, oldest first (`Message.has_history`).
    func messageRevisions(_ acc: String, chat: String, id: String) async throws -> [TackyTypes.MessageRevision] {
        try await backend.call(TackyWire.Message.revisions(acc: acc, chat: chat, id: id))
    }

    func messageRetract(_ acc: String, chat: String, id: String) async {
        await backend.tell(TackyWire.Message.retract(acc: acc, chat: chat, id: id))
    }

    /// Toggle one emoji on a row; the outcome is `message Reactions`. A
    /// request, not a notify: the backend refuses anything that is not one
    /// emoji (XEP-0444: text, two emoji) and a secret chat's reaction, and
    /// the refusal is its reply, thrown here in its words.
    func messageReact(_ acc: String, chat: String, id: String, emoji: String) async throws {
        _ = try await backend.request(TackyWire.Message.react(acc: acc, chat: chat, emoji: emoji, id: id))
    }

    func messageReactClear(_ acc: String, chat: String, id: String) async {
        await backend.tell(TackyWire.Message.clearReactions(acc: acc, chat: chat, id: id))
    }

    /// Send a failed row again; `plaintext` drops OMEMO for this one send.
    func messageResend(_ acc: String, chat: String, id: String, plaintext: Bool = false) async {
        await backend.notify(TackyWire.Message.resend(acc: acc, chat: chat, id: id, plaintext: plaintext))
    }

    func messageRetryUpload(_ acc: String, chat: String, id: String) async {
        await backend.tell(TackyWire.Message.retryUpload(acc: acc, chat: chat, id: id))
    }

    /// Every row of ours whose file is still only on this device --
    /// `uploading`, or `failed` and waiting for `retry_upload` -- with the
    /// path it is sent from, oldest first.
    func messagePendingUploads(_ acc: String) async throws -> [TackyTypes.PendingUpload] {
        try await backend.call(TackyWire.Message.pendingUploads(acc: acc))
    }

    /// Several files as one message, an album: each a path the backend
    /// uploads or a url already uploaded, the caption with them. Into an
    /// encrypted chat the backend sends them one by one and the caption
    /// after; either way every row comes back as `message New`.
    func messageSendAlbum(
        _ acc: String, chat: String, files: [TackyTypes.AlbumFile], caption: String = "", replyToID: String? = nil, silent: Bool = false
    ) async {
        await backend.tell(TackyWire.Message.sendAlbum(
            acc: acc, chat: chat, files: files, caption: caption, replyToId: replyToID, silent: silent ? true : nil
        ))
    }

    /// Delete rows from this device only, by their row ids (since 1.2.0):
    /// nothing is retracted, the others keep them; `message Deleted` follows.
    func messageDelete(_ acc: String, chat: String, ids: [String]) async throws {
        _ = try await backend.request(TackyWire.Message.delete(acc: acc, chat: chat, ids: ids))
    }

    /// Forward from the backend's own row; the copy arrives as a `New` in `to`.
    func messageForward(_ acc: String, chat: String, id: String, to: String) async {
        await backend.tell(TackyWire.Message.forward(acc: acc, chat: chat, to: to, id: id))
    }

    func messageMarkOwnRead(_ acc: String, chat: String, id: String) async {
        await backend.tell(TackyWire.Message.markOwnRead(acc: acc, chat: chat, id: id))
    }

    /// Our read watermark in a chat (`message own_read`); 0 when none is kept.
    func messageOwnRead(_ acc: String, chat: String) async throws -> Int64 {
        try await backend.call(TackyWire.Message.ownRead(acc: acc, chat: chat)).timestamp ?? 0
    }

    /// The oldest read message a correction made unread again (libtacky 1.4), nil when there is none.
    func messageUnreadAgain(_ acc: String, chat: String) async throws -> (id: String, timestamp: Int64)? {
        let reply = try await backend.call(TackyWire.Message.ownRead(acc: acc, chat: chat))
        guard let id = reply.unreadAgainId, !id.isEmpty, let timestamp = reply.unreadAgainTs, timestamp > 0 else { return nil }
        return (id, timestamp)
    }

    /// The same watermark with how many rows are unread past it.
    func messageReadPoint(_ acc: String, chat: String) async throws -> (timestamp: Int64, unread: Int) {
        let reply = try await backend.call(TackyWire.Message.ownRead(acc: acc, chat: chat))
        return (reply.timestamp ?? 0, reply.unread ?? 0)
    }

    /// Who read a chat, each reader's newest XEP-0333 displayed marker and
    /// when it came (`read_at`), newest read first: a room's occupants, a 1:1
    /// chat's peer (libtacky 1.2.22); empty for a room's private chat (ChatReaders.swift).
    func messageReaders(_ acc: String, chat: String) async throws -> [TackyTypes.MessageReader] {
        try await backend.call(TackyWire.Message.readers(acc: acc, chat: chat))
    }

    /// The XEP-0333 `displayed` marker to the peer in a 1:1 (and the XEP-0490
    /// read point for our other devices); in a room only the XEP-0490 read point.
    func messageMarkDisplayed(_ acc: String, chat: String, id: String) async {
        await backend.tell(TackyWire.Message.markDisplayed(acc: acc, chat: chat, id: id))
    }

    /// XEP-0085: `active`, `composing`, `paused`, `inactive`, `gone`.
    func messageChatState(_ acc: String, chat: String, state: String) async {
        await backend.tell(TackyWire.Message.chatState(acc: acc, chat: chat, state: state))
    }

    /// Rows removed; events `message Cleared` and `chatlist Changed`.
    func messageClearHistory(_ acc: String, chat: String? = nil) async throws {
        _ = try await backend.request(TackyWire.Message.clearHistory(acc: acc, chat: chat))
    }

    /// A XEP-0363 slot for a file this client uploads itself; `size` is the
    /// plaintext size, the backend adds the GCM tag when it says `encrypt`.
    func messageUploadSlot(_ acc: String, chat: String, name: String, size: Int64, mime: String) async throws -> UploadSlot {
        UploadSlot(try await backend.request(TackyWire.Message.uploadSlot(acc: acc, chat: chat, name: name, size: Int(size), mime: mime)))
    }

    /// Whether a file for the chat goes up encrypted now, as its message would go.
    func messageUploadEncrypt(_ acc: String, chat: String) async throws -> Bool {
        try await backend.request(TackyWire.Message.uploadEncrypt(acc: acc, chat: chat)).boolValue
    }

    /// Send a share whose bytes are already on a server; the row arrives as `message New`.
    func messageSendFile(
        _ acc: String,
        chat: String,
        url: String,
        name: String = "",
        size: Int64? = nil,
        mime: String = "",
        thumb: String = "",
        thumbWidth: Int = 0,
        thumbHeight: Int = 0,
        kind: String? = nil,
        durationMilliseconds: Int64 = 0,
        hash: String? = nil,
        caption: String = "",
        replyToID: String? = nil,
        options: ChatSendOptions = ChatSendOptions()
    ) async {
        await backend.tell(TackyWire.Message.sendFile(
            acc: acc,
            chat: chat,
            caption: caption.isEmpty ? nil : caption,
            duration: kind == nil ? nil : Int(durationMilliseconds),
            hash: hash,
            kind: kind,
            mime: mime,
            name: name,
            replyToId: replyToID,
            silent: options.silent ? true : nil,
            size: size.map { JSONValue.number(Double($0)) } ?? JSONValue.string(""),
            spoiler: options.spoiler == nil ? nil : true,
            spoilerHint: options.spoiler.flatMap { $0.isEmpty ? nil : $0 },
            thumb: thumb,
            thumbHeight: thumbHeight,
            thumbWidth: thumbWidth,
            url: url
        ))
    }

    /// MEDIA.md §5.1: the chat's media rows of one kind, newest first.
    func messageMedia(_ acc: String, chat: String, kind: String, limit: Int = 60, before: Int64? = nil) async throws -> [TackyMessage] {
        try await backend.request(TackyWire.Message.media(acc: acc, chat: chat, kind: kind, before: before, limit: limit)).arrayValue.map(TackyMessage.init)
    }

    func messageMediaCounts(_ acc: String, chat: String) async throws -> [String: Int] {
        try await backend.request(TackyWire.Message.mediaCounts(acc: acc, chat: chat)).objectValue.mapValues(\.intValue)
    }

    /// The chat's XEP-0201 threads, newest activity first, roots included where stored.
    func messageThreads(_ acc: String, chat: String) async throws -> [TackyTypes.ThreadRow] {
        try await backend.call(TackyWire.Message.threads(acc: acc, chat: chat))
    }

    /// The thread the message at `timestamp` opens (THREADS.md §2): its id and
    /// the thread the message is itself in; `thread` is "" for a message that
    /// has no id yet and so cannot anchor one.
    func messageThreadID(_ acc: String, chat: String, id: String) async throws -> TackyTypes.MessageThreadAnchor {
        try await backend.call(TackyWire.Message.threadId(acc: acc, chat: chat, id: id))
    }

    /// Whether a file for this chat would go straight to the contact's device
    /// (JINGLE-FT.md §3.2): the full JID it would go to, or "" for a room, a
    /// chat with oneself, a contact with no capable device online, or the
    /// setting off.
    func messageP2PTarget(_ acc: String, chat: String, size: Int64 = 0) async throws -> String {
        try await backend.request(TackyWire.Message.p2pTarget(acc: acc, chat: chat, size: size > 0 ? Int(size) : nil)).stringValue
    }

    /// The url of a file this client uploaded for a row the backend already
    /// has: the answer to `message UploadNeeded`.
    func messageUploaded(_ acc: String, chat: String, id: String, url: String) async {
        await backend.tell(TackyWire.Message.uploaded(acc: acc, chat: chat, url: url, id: id))
    }

    /// Whether a chat's archive can search text, so a "Server" leg is worth
    /// offering. A refused form request throws the server's words, and is
    /// asked again next time (it answered false before libtacky 1.0.0-beta4).
    /// A chat's disappearing-messages timer in seconds, 0 when off; "not implemented" from a libtacky without it.
    func ephemeralTimer(_ acc: String, jid: String) async throws -> Int {
        try await backend.request(TackyWire.Ephemeral.getTimer(acc: acc, jid: jid)).intValue
    }

    /// Set a chat's disappearing-messages timer for both sides; 0 turns it off.
    func ephemeralSetTimer(_ acc: String, jid: String, seconds: Int) async throws {
        _ = try await backend.request(TackyWire.Ephemeral.setTimer(acc: acc, jid: jid, seconds: seconds))
    }

    func mamFulltextSupported(_ acc: String, chat: String) async throws -> Bool {
        try await backend.request(TackyWire.Mam.fulltextSupported(acc: acc, chat: chat)).boolValue
    }

    /// `{from_jid: name}` for everyone who has written in a chat.
    func authorGet(_ acc: String, chat: String) async throws -> [String: String] {
        try await backend.request(TackyWire.Author.get(acc: acc, chat: chat)).objectValue.mapValues(\.stringValue)
    }
}

// MARK: - Files

extension TackyAPI {
    /// The plain bytes of a file the backend holds (a `p2p:` url no HTTP GET
    /// could fetch), decrypted when it keeps ciphertext. With `path`, our own
    /// file the backend was handed by path is read from there first, and the
    /// url is what it falls back to.
    func fileRead(_ acc: String, url: String, path: String? = nil) async throws -> Data {
        let reply = try await backend.request(TackyWire.File.read(acc: acc, path: path, url: url))
        return reply["bytes"].base64Data ?? reply.base64Data ?? Data()
    }

    /// The thumbnail this client drew for an attachment and kept in the
    /// account's store, or nil when none is kept. `width` and `height` are
    /// the original's, as they were kept.
    func fileThumbnail(_ acc: String, url: String) async throws -> TackyTypes.FileThumbnail? {
        let reply = try await backend.request(TackyWire.File.getThumbnail(acc: acc, url: url))
        guard !reply["data"].stringValue.isEmpty else { return nil }
        return TackyTypes.FileThumbnail(fromWire: reply)
    }

    /// Keep a thumbnail drawn for an attachment in the account's store.
    func fileKeepThumbnail(_ acc: String, url: String, data: Data, mime: String, width: Int, height: Int) async {
        await backend.notify(TackyWire.File.setThumbnail(acc: acc, data: data, height: height, mime: mime, url: url, width: width))
    }

    /// Drop what the backend keeps for an attachment, its kept thumbnail included.
    func fileUncache(_ acc: String, url: String) async {
        await backend.notify(TackyWire.File.uncache(acc: acc, url: url))
    }

    /// Whether a file the backend was handed by path is still there (`file
    /// describe -path`, its `downloaded`): what a failed upload is retried from.
    func fileOnDisk(_ acc: String, path: String) async throws -> Bool {
        try await backend.request(TackyWire.File.describe(acc: acc, path: path, url: ""))["downloaded"].boolValue
    }

    // Direct file transfers (JINGLE-FT.md §3.9).

    /// Take a file a contact offered (`file Update` with state `offered`).
    func fileAccept(_ acc: String, id: Int) async {
        await backend.tell(TackyWire.File.accept(acc: acc, id: id))
    }

    /// Refuse one.
    func fileDecline(_ acc: String, id: Int) async {
        await backend.tell(TackyWire.File.decline(acc: acc, id: id))
    }

    /// Stop a transfer, in either direction.
    func fileCancel(_ acc: String, id: Int) async {
        await backend.notify(TackyWire.File.cancel(acc: acc, id: id))
    }
}

// MARK: - Calls history

extension TackyAPI {
    /// Rows whose `content.type == "call"`, newest first.
    func callsHistory(_ acc: String, limit: Int = 50, before: Int64? = nil) async throws -> [TackyMessage] {
        try await backend.request(TackyWire.Calls.history(acc: acc, before: before, limit: limit)).arrayValue.map(TackyMessage.init)
    }

    /// Take one ended call off the history (the row stays in its chat).
    func callsHide(_ acc: String, chat: String, id: String) async throws {
        _ = try await backend.request(TackyWire.Calls.hide(acc: acc, chat: chat, id: id))
    }
}

// MARK: - Roster, presence, names

extension TackyAPI {
    func rosterRequest(_ acc: String) async {
        await backend.tell(TackyWire.Roster.request(acc: acc))
    }

    func rosterGet(_ acc: String) async throws -> [RosterItem] {
        try await backend.request(TackyWire.Roster.get(acc: acc)).arrayValue.map(RosterItem.init)
    }

    /// What an address is before it is added or followed: a person, a gateway's user, a room, a
    /// service, an unreachable server or no address (`roster identify`, asked through our server).
    func rosterIdentify(_ acc: String, address: String) async throws -> TackyTypes.AddressIdentity {
        try await backend.call(TackyWire.Roster.identify(acc: acc, address: address))
    }

    /// Add and ask for their presence; leave `name` out when empty.
    func rosterAdd(_ acc: String, jid: String, name: String? = nil) async {
        await backend.notify(TackyWire.Roster.add(acc: acc, jid: jid, name: name.flatMap { $0.isEmpty ? nil : $0 }))
    }

    func rosterRename(_ acc: String, jid: String, name: String) async {
        await backend.notify(TackyWire.Roster.item(acc: acc, jid: jid, name: name))
    }

    func rosterRemove(_ acc: String, jid: String) async {
        await backend.notify(TackyWire.Roster.remove(acc: acc, jid: jid))
    }

    func rosterApprove(_ acc: String, jid: String) async {
        await backend.notify(TackyWire.Roster.approve(acc: acc, jid: jid))
    }

    func rosterDeny(_ acc: String, jid: String) async {
        await backend.notify(TackyWire.Roster.deny(acc: acc, jid: jid))
    }

    /// Withdraw our request, or stop receiving their presence (`unsubscribe`).
    func rosterUnsubscribe(_ acc: String, jid: String) async {
        await backend.notify(TackyWire.Roster.unsubscribe(acc: acc, jid: jid))
    }

    /// Approve their subscription before they ask (RFC 6121 3.4); throws
    /// where the server has no pre-approval, having sent nothing.
    func rosterPreapprove(_ acc: String, jid: String) async throws {
        _ = try await backend.request(TackyWire.Roster.preapprove(acc: acc, jid: jid))
    }

    /// XEP-0379: a one-time `xmpp:` URI to hand someone in person.
    func rosterInvite(_ acc: String) async throws -> String {
        try await backend.request(TackyWire.Roster.invite(acc: acc)).stringValue
    }

    /// Accept an invitation link; answers the bare JID.
    func rosterAcceptInvite(_ acc: String, uri: String) async throws -> String {
        try await backend.request(TackyWire.Roster.acceptInvite(acc: acc, uri: uri)).stringValue
    }

    /// XEP-0012: how long ago the contact was last online, as their server
    /// answers (libtacky 1.1.5); throws its refusal.
    func rosterLastActivity(_ acc: String, jid: String) async throws -> TackyTypes.LastActivity {
        try await backend.call(TackyWire.Roster.lastActivity(acc: acc, jid: jid))
    }

    func presenceGet(_ acc: String, jid: String) async throws -> TackyPresence {
        TackyPresence(try await backend.request(TackyWire.Presence.get(acc: acc, jid: jid)))
    }

    func presenceResources(_ acc: String, jid: String) async throws -> [String: TackyPresence] {
        try await backend.request(TackyWire.Presence.resources(acc: acc, jid: jid)).objectValue.mapValues(TackyPresence.init)
    }

    /// Our own presence as last set: `show`, `status`, `priority`. The
    /// backend keeps it in the account's settings and sends it at every bind.
    func presenceOwn(_ acc: String) async throws -> JSONValue {
        try await backend.request(TackyWire.Presence.own(acc: acc))
    }

    /// Set our presence (`available`, `chat`, `away`, `xa`, `dnd`) and its
    /// text; `""` clears the text. Kept across restarts; sent now when the
    /// stream is up, at the next bind otherwise.
    func presenceSet(_ acc: String, show: String = "available", status: String) async throws {
        _ = try await backend.request(TackyWire.Presence.set(acc: acc, show: show, status: status))
    }

    func presenceIsOnline(_ acc: String, jid: String) async throws -> Bool {
        try await backend.request(TackyWire.Presence.isOnline(acc: acc, jid: jid)).boolValue
    }

    func nickGet(_ acc: String, jid: String) async throws -> String {
        try await backend.request(TackyWire.Nick.get(acc: acc, jid: jid)).stringValue
    }

    /// A request: a save is done when this replies.
    func nickSet(_ acc: String, nick: String) async throws {
        _ = try await backend.request(TackyWire.Nick.set(acc: acc, nick: nick))
    }

    func nickPublish(_ acc: String, nick: String) async throws {
        _ = try await backend.request(TackyWire.Nick.publish(acc: acc, nick: nick))
    }

    /// Their public vCard: the schema's VcardCard, the card's common fields
    /// with `email` and `tel` as lists, of which the app reads the four name
    /// fields (`fn`, `given`, `family`, `nickname`).
    func vcardFetch(_ acc: String, jid: String) async throws -> VCardInfo {
        VCardInfo(card: try await backend.call(TackyWire.Vcard.fetch(acc: acc, jid: jid)))
    }

    /// The account's own cached vCard (`fetched` false before the first
    /// fetch). vcard.tcl's `get` has no `-jid`: a contact's card is `vcardFetch`.
    func vcardOwn(_ acc: String) async throws -> VCardInfo {
        VCardInfo(try await backend.request(TackyWire.Vcard.get(acc: acc)))
    }

    func vcardSetName(_ acc: String, fullName: String, given: String, family: String, nickname: String) async throws {
        _ = try await backend.request(TackyWire.Vcard.setName(acc: acc, family: family, fn: fullName, given: given, nickname: nickname))
    }

    func vcardClearName(_ acc: String) async throws {
        _ = try await backend.request(TackyWire.Vcard.clearName(acc: acc))
    }

    /// Who sees our profile (since 1.2.1): `contacts`, `basic` (picture and
    /// nick public) or `public`; never chosen, the card's own access.
    func vcardVisibility(_ acc: String) async throws -> String {
        try await backend.request(TackyWire.Vcard.visibility(acc: acc)).stringValue
    }

    /// Sets the level on the avatar's and the nick's nodes and the vCard.
    func vcardSetVisibility(_ acc: String, level: String) async throws {
        _ = try await backend.request(TackyWire.Vcard.setVisibility(acc: acc, level: level))
    }
}

// MARK: - MUC and bookmarks

extension TackyAPI {
    func mucIsJoined(_ acc: String, jid: String) async throws -> Bool {
        try await backend.request(TackyWire.Muc.isJoined(acc: acc, jid: jid)).boolValue
    }

    func mucMyNick(_ acc: String, jid: String) async throws -> String {
        try await backend.request(TackyWire.Muc.myNick(acc: acc, jid: jid)).stringValue
    }

    func mucGetSubject(_ acc: String, jid: String) async throws -> String {
        try await backend.request(TackyWire.Muc.getSubject(acc: acc, jid: jid)).stringValue
    }

    func mucOccupants(_ acc: String, jid: String) async throws -> [TackyTypes.Occupant] {
        try await backend.call(TackyWire.Muc.occupants(acc: acc, jid: jid))
    }

    func mucConfigGet(_ acc: String, jid: String) async throws -> DataForm {
        DataForm(try await backend.request(TackyWire.Muc.getConfig(acc: acc, jid: jid)))
    }

    func bookmarksRequest(_ acc: String) async {
        await backend.tell(TackyWire.Bookmarks.request(acc: acc))
    }

    func bookmarksGet(_ acc: String) async throws -> [TackyTypes.Bookmark] {
        try await backend.call(TackyWire.Bookmarks.get(acc: acc))
    }

    func bookmarksNick(_ acc: String, jid: String, nick: String) async {
        await backend.notify(TackyWire.Bookmarks.nick(acc: acc, jid: jid, nick: nick))
    }

    /// Join a room and keep it: a bookmark with autojoin set (`bookmarks item`).
    func bookmarksJoin(_ acc: String, jid: String, nick: String = "", password: String = "") async {
        await backend.tell(TackyWire.Bookmarks.item(
            acc: acc, jid: jid, autojoin: true,
            nick: nick.isEmpty ? nil : nick,
            password: password.isEmpty ? nil : password
        ))
    }

    /// Leave the room; the bookmark stays with autojoin off (`bookmarks leave`).
    func bookmarksLeave(_ acc: String, jid: String) async {
        await backend.notify(TackyWire.Bookmarks.leave(acc: acc, jid: jid))
    }

    /// Leave the room and forget it: the bookmark is retracted (`bookmarks remove`).
    func bookmarksRemove(_ acc: String, jid: String) async {
        await backend.tell(TackyWire.Bookmarks.remove(acc: acc, jid: jid))
    }
}

// MARK: - Colours (XEP-0392)

extension TackyAPI {
    /// Colours for a list of JIDs and a list of nicks in one round trip,
    /// keyed by the input as given; the backend hashes and converts.
    func colorBatch(jids: [String], nicks: [String]) async throws -> [String: String] {
        try await backend.call(TackyWire.Color.batch(jids: jids, nicks: nicks))
    }

    /// One colour, with the angle and the bytes beside the hex.
    func colorFor(_ text: String) async throws -> TackyTypes.ColorOfReply {
        try await backend.call(TackyWire.Color.of(text: text))
    }
}

// MARK: - Avatars

extension TackyAPI {
    /// Keep this JID's avatar current and push its hash as `avatar Update`,
    /// including one the backend already holds: the first read.
    func avatarVisible(_ acc: String, jid: String) async {
        await backend.notify(TackyWire.Avatar.visible(acc: acc, jid: jid))
    }

    func avatarInvisible(_ acc: String, jid: String) async {
        await backend.notify(TackyWire.Avatar.invisible(acc: acc, jid: jid))
    }

    func avatarRefresh(_ acc: String, jid: String) async {
        await backend.tell(TackyWire.Avatar.refresh(acc: acc, jid: jid))
    }

    /// The published bytes, addressed by the hash an `avatar Update` carried; never resized.
    func avatarData(_ acc: String, hash: String) async throws -> Data {
        guard let data = try await backend.request(TackyWire.Avatar.data(acc: acc, hash: hash)).base64Data else {
            throw TackyError.badReply("avatar data is not base64")
        }
        return data
    }

    /// Publish this account's own picture (XEP-0084); the new one arrives as an `avatar Update`.
    /// A `type` other than `image/png` needs `png` beside it (every XEP-0084
    /// avatar offers a PNG, and its hash names the avatar): the backend
    /// refuses the publish without one. Both callers encode a PNG, so they
    /// send `data` alone.
    func avatarPublish(_ acc: String, data: Data, type: String = "image/png", png: Data? = nil, width: Int, height: Int) async throws {
        _ = try await backend.request(TackyWire.Avatar.publish(acc: acc, data: data, height: height, png: png, type: type, width: width))
    }

    func avatarDisable(_ acc: String) async throws {
        _ = try await backend.request(TackyWire.Avatar.disable(acc: acc))
    }
}

// MARK: - OMEMO

extension TackyAPI {
    func omemoTrustList(_ acc: String, jid: String) async throws -> [OmemoTrustRow] {
        try await backend.request(TackyWire.Omemo.trustList(acc: acc, jid: jid)).arrayValue.map(OmemoTrustRow.init)
    }

    /// A notify; the outcome is `omemo Enabled`.
    func omemoSetEnabled(_ acc: String, jid: String, enabled: Bool) async {
        await backend.tell(TackyWire.Omemo.setEnabled(acc: acc, jid: jid, value: enabled))
    }

    func omemoIsEnabled(_ acc: String, jid: String) async throws -> Bool {
        try await backend.request(TackyWire.Omemo.isEnabled(acc: acc, jid: jid)).boolValue
    }

    /// Whether a chat is encrypted, whether that is the user's choice, and why.
    func omemoChatState(_ acc: String, jid: String) async throws -> TackyTypes.OmemoChatState {
        try await backend.call(TackyWire.Omemo.chatState(acc: acc, jid: jid))
    }

    /// What OMEMO can do in a room, by its bare JID; `omemo RoomStatus` follows each change.
    func omemoRoomStatus(_ acc: String, jid: String) async throws -> TackyTypes.OmemoRoomStatus {
        try await backend.call(TackyWire.Omemo.roomStatus(acc: acc, jid: jid))
    }

    /// Our own published identities, read from the server.
    func omemoOwnDevices(_ acc: String) async throws -> [TackyTypes.OmemoOwnDevice] {
        try await backend.call(TackyWire.Omemo.ownDevices(acc: acc))
    }

    /// Take one of our other devices off our device lists and delete its keys.
    @discardableResult
    func omemoWipeOwnDevice(_ acc: String, device: Int) async throws -> TackyTypes.OmemoWipe {
        try await backend.call(TackyWire.Omemo.wipeOwnDevice(acc: acc, device: device))
    }

    /// "Clear inactive devices": the keys of a JID's devices no list names any more; answers how many.
    @discardableResult
    func omemoForgetInactive(_ acc: String, jid: String) async throws -> Int {
        try await backend.call(TackyWire.Omemo.forgetInactive(acc: acc, jid: jid))
    }

    func omemoSetDeviceLabel(_ acc: String, label: String) async {
        await backend.tell(TackyWire.Omemo.setDeviceLabel(acc: acc, label: label))
    }

    func omemoSetBlindTrust(_ acc: String, enabled: Bool) async {
        await backend.tell(TackyWire.Omemo.setBlindTrust(acc: acc, value: enabled))
    }

    func omemoBlindTrust(_ acc: String) async throws -> Bool {
        try await backend.request(TackyWire.Omemo.blindTrust(acc: acc)).boolValue
    }

    func omemoOwnFingerprint(_ acc: String) async throws -> String {
        try await backend.request(TackyWire.Omemo.ownFingerprint(acc: acc)).stringValue
    }

    func omemoDeviceID(_ acc: String) async throws -> Int {
        try await backend.request(TackyWire.Omemo.deviceId(acc: acc)).intValue
    }

    /// A device's label; for this device, the one `omemo set_device_label`
    /// kept (the client's name when none was set), OMEMO 2 on or off.
    func omemoDeviceLabel(_ acc: String, jid: String, device: Int) async throws -> String {
        try await backend.request(TackyWire.Omemo.deviceLabel(acc: acc, device: device, jid: jid)).stringValue
    }

    /// `trusted`, `untrusted`, `undecided`; one notify per device. `blind`
    /// trusts without the user having compared the key: the device reads
    /// as trusted but not verified, as blind trust would have taken it.
    func omemoTrust(_ acc: String, jid: String, device: Int, state: String, blind: Bool = false) async {
        await backend.tell(TackyWire.Omemo.trust(acc: acc, device: device, jid: jid, state: state, blind: blind ? true : nil))
    }

    /// Fetch the peer's keys ahead of the first send; notify only.
    func omemoPrepareChat(_ acc: String, jid: String) async {
        await backend.tell(TackyWire.Omemo.prepareChat(acc: acc, jid: jid))
    }

    /// Re-key every known device of the peer now (a fresh bundle and a key
    /// transport each); trust is untouched. Replies with how many; refused
    /// while no device of the peer is known.
    @discardableResult
    func omemoResetSessions(_ acc: String, jid: String) async throws -> Int {
        try await backend.request(TackyWire.Omemo.resetSessions(acc: acc, jid: jid)).intValue
    }

    /// Re-emit the trust list, the enabled state and blind trust, for a screen
    /// that attaches. The backend's `pull` repeats one event per call and
    /// needs its name (omemo.tcl), so this is three frames.
    func omemoPull(_ acc: String, jid: String) async {
        for event in ["TrustList", "Enabled", "BlindTrust"] {
            await backend.tell(TackyWire.Omemo.pull(acc: acc, event: event, jid: jid))
        }
    }

    /// Have `omemo NewDevice` told again for every device of every JID
    /// still waiting for the user's word, for an app that was not there
    /// when it first came. Since libtacky 1.2.0 a pull before the account's
    /// trust list is read waits for it, so a device another of our devices
    /// decided about meanwhile is not told.
    func omemoPullNewDevices(_ acc: String) async {
        await backend.tell(TackyWire.Omemo.pull(acc: acc, event: "NewDevice"))
    }
}

// MARK: - Registration (XEP-0077, keyed by a client-chosen token)

extension TackyAPI {
    /// `domain` is the server asked for an account; `host`, beside it, only
    /// where to dial (register.tcl: `-host` alone is the old spelling of the
    /// domain, kept for one release).
    /// `challenge` (`pow` or `captcha`) is the one to answer when the form
    /// offers both; the backend's default is `pow`.
    func registerConnect(
        token: String,
        domain: String,
        host: String? = nil,
        port: Int? = nil,
        tls: String? = nil,
        url: String? = nil,
        challenge: String? = nil
    ) async {
        await backend.notify(TackyWire.Register.connect(
            challenge: challenge,
            domain: domain,
            host: host,
            port: port,
            tls: tls,
            token: token,
            url: url
        ))
    }

    func registerForm(token: String) async throws -> DataForm {
        DataForm(try await backend.request(TackyWire.Register.form(token: token)))
    }

    /// A CAPTCHA's bytes, once `register MediaReady` has named the field.
    func registerMedia(token: String, variable: String) async throws -> Data {
        guard let data = try await backend.request(TackyWire.Register.media(var: variable, token: token)).base64Data else {
            throw TackyError.badReply("registration media is not base64")
        }
        return data
    }

    /// A string per field, a list for a `*-multi` one; the verdict is `Success` or `Error`.
    func registerSubmit(token: String, values: [String: JSONValue]) async {
        await backend.notify(TackyWire.Register.submit(values: values, token: token))
    }

    func registerCancel(token: String) async {
        await backend.notify(TackyWire.Register.cancel(token: token))
    }

    /// Answer the other XEP-0158 challenge (`pow` or `captcha`) of a form
    /// that offers both: `Form` fires again with the form rebuilt.
    func registerSetChallenge(token: String, challenge: String) async {
        await backend.notify(TackyWire.Register.setChallenge(challenge: challenge, token: token))
    }
}

// MARK: - Server capabilities

extension TackyAPI {
    func capsServerFeatures(_ acc: String) async throws -> [String] {
        try await backend.request(TackyWire.Caps.serverFeatures(acc: acc)).stringArray
    }

    func capsServerIdentities(_ acc: String) async throws -> [ServerIdentity] {
        try await backend.request(TackyWire.Caps.serverIdentities(acc: acc)).arrayValue.map(ServerIdentity.init)
    }

    /// `jabber:iq:version` of a JID; a refusal (or no answer) throws the backend's words.
    func capsSoftwareVersion(_ acc: String, to: String) async throws -> SoftwareVersion {
        SoftwareVersion(try await backend.request(TackyWire.Caps.softwareVersion(acc: acc, to: to)))
    }

    /// XEP-0202: the time an entity (a full JID: one of their devices) says
    /// it is, its zone offset and its clock's offset from ours; a refusal
    /// (a stranger, a client that does not tell) throws.
    func capsTime(_ acc: String, to: String) async throws -> TackyTypes.CapsTimeReply {
        try await backend.call(TackyWire.Caps.time(acc: acc, to: to))
    }

    /// XEP-0215: the server's external services as ICE server URLs, a list
    /// or one space-separated string (`RelayAvailability.hasTurn`).
    func extdiscoFetch(_ acc: String) async throws -> JSONValue {
        try await backend.request(TackyWire.Extdisco.fetch(acc: acc))
    }
}

// MARK: - Push (XEP-0357)

extension TackyAPI {
    /// `unknown`, `unsupported`, `supported`.
    func pushSupported(_ acc: String) async throws -> String {
        try await backend.request(TackyWire.Push.supported(acc: acc)).stringValue
    }

    /// Declare a target this device wants registered; re-sent with every
    /// sibling on each fresh session, so APNs and PushKit tokens correlate.
    func pushSetTarget(_ acc: String, serviceJID: String, node: String, options: [String: String]) async {
        await backend.tell(TackyWire.Push.setTarget(acc: acc, node: node, options: options.mapValues(JSONValue.string), serviceJid: serviceJID))
    }

    func pushRemoveTarget(_ acc: String, serviceJID: String, node: String) async {
        await backend.notify(TackyWire.Push.removeTarget(acc: acc, node: node, serviceJid: serviceJID))
    }
}

// MARK: - Calls

extension TackyAPI {
    /// Ring a contact; the reply is the call's sid, and `calls Outgoing` precedes it.
    func callsStart(_ acc: String, to: String, video: Bool) async throws -> String {
        try await backend.request(TackyWire.Calls.start(acc: acc, to: to, video: video)).stringValue
    }

    func callsAccept(_ acc: String, sid: String) async {
        await backend.tell(TackyWire.Calls.accept(acc: acc, sid: sid))
    }

    /// XEP-0167 `<mute/>` or `<unmute/>` for the call's audio: the peer's screen can say we are muted.
    /// Needs the Jingle session, so a call still ringing is refused; nothing is made of the refusal.
    func callsSetMute(_ acc: String, sid: String, muted: Bool) async {
        _ = try? await backend.request(TackyWire.Calls.setMute(acc: acc, on: muted, sid: sid, media: "audio"))
    }

    func callsReject(_ acc: String, sid: String, reason: String = "decline") async {
        await backend.tell(TackyWire.Calls.reject(acc: acc, sid: sid, reason: reason))
    }

    func callsHangup(_ acc: String, sid: String, reason: String = "success") async {
        await backend.tell(TackyWire.Calls.hangup(acc: acc, sid: sid, reason: reason))
    }

    func callsSetVideo(_ acc: String, sid: String, on: Bool) async {
        await backend.tell(TackyWire.Calls.setVideo(acc: acc, on: on, sid: sid))
    }

    /// Every call in flight for an account.
    func callsList(_ acc: String) async throws -> [CallRow] {
        try await backend.request(TackyWire.Calls.list(acc: acc)).arrayValue.map(CallRow.init)
    }

    /// The `host` media backend's answers (media_host.tcl): `localDescription`
    /// `{sdp, sdpType}`, `iceCandidate {candidate, mid?}`, `gatheringState
    /// {state}`, `connectionState {state}`, `track {track, kind, mid}`,
    /// `error {op, reason}`; every one carries `pc` and `type`.
    func mediaHostEvent(pc: String, type: String, fields: TackyArgs) async {
        // The event's own fields ride beside the two the schema names.
        await backend.tell(TackyWire.Media.hostEvent(pc: pc, type: type).merging(fields))
    }

    func mediaBackend() async throws -> String {
        try await backend.request(TackyWire.Media.backend()).stringValue
    }

    // The remote media engine's four reports, in reply to `calls
    // MediaOpen`/`MediaRemote`/`MediaCandidate`/`MediaClose`; notifies,
    // which the backend turns into Jingle. The strings are the peer
    // connection's own.

    /// `type` is `offer` or `answer`.
    func callsLocalDescription(_ acc: String, sid: String, sdp: String, type: String) async {
        await backend.tell(TackyWire.Calls.localDescription(acc: acc, sdp: sdp, sid: sid, type: type))
    }

    func callsLocalCandidate(_ acc: String, sid: String, candidate: String, mid: String) async {
        await backend.tell(TackyWire.Calls.localCandidate(acc: acc, candidate: candidate, mid: mid, sid: sid))
    }

    func callsMediaState(_ acc: String, sid: String, state: String) async {
        await backend.tell(TackyWire.Calls.mediaState(acc: acc, sid: sid, state: state))
    }

    /// This side could not do its half; the backend ends the session properly.
    func callsMediaFailed(_ acc: String, sid: String, reason: String) async {
        await backend.tell(TackyWire.Calls.mediaFailed(acc: acc, reason: reason, sid: sid))
    }

    // The data channel's three reports (JINGLE-FT.md §2.3), for a peer
    // connection the backend opened with `data 1`: it carries a file.

    /// `open` or `closed`.
    func callsDataState(_ acc: String, sid: String, state: String) async {
        await backend.tell(TackyWire.Calls.dataState(acc: acc, sid: sid, state: state))
    }

    func callsDataMessage(_ acc: String, sid: String, bytes: Data) async {
        await backend.tell(TackyWire.Calls.dataMessage(acc: acc, b64: bytes, sid: sid))
    }

    /// The send buffer fell under the low mark: the backend may hand over another window.
    func callsDataLow(_ acc: String, sid: String) async {
        await backend.tell(TackyWire.Calls.dataLow(acc: acc, sid: sid))
    }
}

// MARK: - Audio and video devices

extension TackyAPI {
    // Process-wide, so no `acc`: one pick applies to every live call on
    // every account. The setters are notifies; `audio PreferredDevice`,
    // `Volume` and `video PreferredCamera` confirm them.

    /// `native` when the backend does a call's media itself, `remote` when it
    /// hands the peer connection to the host.
    func audioEngine() async throws -> TackyTypes.MediaEngine {
        try await backend.call(TackyWire.Audio.engine())
    }

    func audioEnumerateDevices() async throws -> TackyTypes.AudioEnumerateDevicesReply {
        try await backend.call(TackyWire.Audio.enumerateDevices())
    }

    /// 0...1 for the microphone (`capture`) or the speaker (`playback`).
    func audioSetVolume(kind: String, volume: Double) async {
        await backend.tell(TackyWire.Audio.setVolume(kind: kind, volume: volume))
    }

    /// Linear gain, 1.0 when never set; the setting table stores text, so it may come as a string.
    func audioGetVolume(kind: String) async throws -> Double {
        let reply = try await backend.request(TackyWire.Audio.getVolume(kind: kind))
        return reply.double ?? Double(reply.stringValue) ?? 1
    }

    /// "" is the system default, which is also what a never-set pref reads as.
    func audioGetPreferredDevice(kind: String) async throws -> String {
        try await backend.request(TackyWire.Audio.getPreferredDevice(kind: kind)).stringValue
    }

    func audioSetPreferredDevice(kind: String, id: String) async {
        await backend.tell(TackyWire.Audio.setPreferredDevice(id: id, kind: kind))
    }

    func videoEnumerateCameras() async throws -> [TackyTypes.CameraDevice] {
        try await backend.call(TackyWire.Video.enumerateCameras())
    }

    func videoGetPreferredCamera() async throws -> String {
        try await backend.request(TackyWire.Video.getPreferredCamera()).stringValue
    }

    func videoSetPreferredCamera(_ id: String) async {
        await backend.tell(TackyWire.Video.setPreferredCamera(id: id))
    }
}

// MARK: - People and gateways

extension TackyAPI {
    func searchServices(_ acc: String) async throws -> [TackyService] {
        try await backend.request(TackyWire.Search.services(acc: acc)).arrayValue.map(TackyService.init)
    }

    func searchForm(_ acc: String, service: String) async throws -> DataForm {
        DataForm(try await backend.request(TackyWire.Search.form(acc: acc, service: service)))
    }

    /// `{rows: [{jid, fields}]}`.
    func searchSubmit(_ acc: String, service: String, form: DataForm, values: [String: JSONValue]) async throws -> [(jid: String, fields: [String: String])] {
        try await backend.request(TackyWire.Search.submit(acc: acc, service: service, values: values, form: form.raw.objectValue))["rows"].arrayValue.map { ($0["jid"].stringValue, $0["fields"].objectValue.mapValues(\.stringValue)) }
    }

    /// One command a JID offers over ad-hoc commands (XEP-0050).
    struct AdhocCommand: Equatable, Sendable {
        let node: String
        let name: String
        let jid: String
    }

    func adhocList(_ acc: String, jid: String) async throws -> [AdhocCommand] {
        try await backend.request(TackyWire.Adhoc.list(acc: acc, jid: jid)).arrayValue.map {
            AdhocCommand(node: $0["node"].stringValue, name: $0["name"].stringValue, jid: $0["jid"].stringValue)
        }
    }

    func adhocExecute(_ acc: String, jid: String, node: String, sessionID: String? = nil, action: String? = nil, form: JSONValue? = nil, values: [String: JSONValue]? = nil) async throws -> JSONValue {
        try await backend.request(TackyWire.Adhoc.execute(
            acc: acc, jid: jid, node: node,
            action: action, form: form?.objectValue, sessionid: sessionID, values: values
        ))
    }
}

// MARK: - Settings and log

extension TackyAPI {
    func settingGet(_ key: String, acc: String? = nil) async throws -> String {
        try await backend.request(TackyWire.Setting.get(key: key, acc: acc)).stringValue
    }

    func settingSet(_ key: String, value: String, acc: String? = nil) async {
        await backend.notify(TackyWire.Setting.set(key: key, value: value, acc: acc))
    }

    /// `verbose`, `debug`, `info`, `warning`, `error`, `fatal`, `none`.
    func logSetLevel(_ level: String) async {
        await backend.tell(TackyWire.Log.setLevel(level: level))
    }

    /// The threshold in force, for the whole log or for one object's subtree.
    func logGetLevel(obj: String? = nil) async throws -> String {
        try await backend.request(TackyWire.Log.getLevel(obj: obj)).stringValue
    }

    /// The native (WebRTC) loggers: `debug` or `none`.
    func logSetNativeLevel(_ level: String) async {
        await backend.tell(TackyWire.Log.setNativeLevel(level: level))
    }

    /// What one native logger is set to; an error means there are none here.
    func logGetNativeLevel(source: String = "libdatachannel") async throws -> String {
        try await backend.request(TackyWire.Log.getNativeLevel(source: source)).stringValue
    }

    func logSetEnabled(_ enabled: Bool) async {
        await backend.tell(TackyWire.Log.setEnabled(enabled: enabled))
    }

    func logGetFile() async throws -> String {
        try await backend.request(TackyWire.Log.getFile()).stringValue
    }

    /// The end of the log file, newest last: the last `lines` lines (the
    /// backend's default, 2000, when nil) of at most its last 2 MiB; `path`
    /// is "" where there is no log file.
    func logRead(lines: Int? = nil) async throws -> TackyTypes.LogTail {
        try await backend.call(TackyWire.Log.read(lines: lines))
    }

    func logWrite(level: String, text: String) async {
        await backend.tell(TackyWire.Log.write(text: text, level: level, obj: "ios"))
    }
// swiftlint:disable:next file_length
}
