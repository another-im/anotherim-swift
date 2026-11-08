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

    init(backend: TackyBackend) {
        self.backend = backend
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

    /// The other side: add the account an `xmpp:…?login` URI names; answers
    /// the bare JID, which the caller then enables.
    /// The provider's sign-in page (XEP-0493 OAuth) for this address, as
    /// anotherim-js asks it: client `anotherim`, named another.im.
    func accountOAuthBegin(_ acc: String, redirect: String) async throws -> URL {
        let reply = try await backend.request(TackyWire.Account.oauthBegin(acc: acc, clientId: "anotherim", clientName: "another.im", redirectUri: redirect))
        guard let url = URL(string: reply["url"].stringValue) else { throw TackyError.badReply("oauth_begin answered no url") }
        return url
    }

    /// The page came back to `url`: the account is added and enabled; answers its address.
    func accountOAuthFinish(_ acc: String, url: String) async throws -> String {
        try await backend.request(TackyWire.Account.oauthFinish(acc: acc, url: url)).stringValue
    }

    func accountAddFromUri(_ uri: String) async throws -> String {
        try await backend.request(TackyWire.Account.addFromUri(uri: uri)).stringValue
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
        automatic: Bool
    ) async throws -> TackyTypes.HttpDownloadReply {
        try await backend.call(
            TackyWire.Http.download(
                id: id,
                url: url,
                acc: acc,
                auto: automatic && acc != nil ? true : nil,
                maxBytes: maxBytes > 0 ? Int(maxBytes) : nil,
                path: path
            ),
            timeout: Self.transferTimeout
        )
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
}

// MARK: - Storage

extension TackyAPI {
    func storageStatus() async throws -> StorageStatus {
        StorageStatus(wire: try await backend.request(TackyWire.Storage.status()).stringValue)
    }

    func storageLockInfo() async throws -> StorageLockInfo {
        // `info` on the wire (storage.tcl routes it to lock_info, a name snit
        // keeps for itself); only `storage/info` has a reply schema, and any
        // other spelling brings the dict back as one JSON string.
        StorageLockInfo(try await backend.request(TackyWire.Storage.info()))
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

    /// Encrypt a plaintext store with a PIN as its first (and only) slot; a
    /// device key is bound to it afterwards with `storageSetPin`.
    func storageEncrypt(pin: String) async throws {
        _ = try await backend.request(TackyWire.Storage.encrypt(pin: pin))
    }

    /// Encrypt a plaintext store with the device slot (K1) as its first slot:
    /// a store with no PIN, which the split then gives K2's main slot.
    func storageEncrypt(key: Data) async throws {
        _ = try await backend.request(TackyWire.Storage.encrypt(key: key))
    }

    /// Remove the PIN slot from every keyring that has it (refused where it
    /// is the last slot).
    func storageClearPin() async throws {
        _ = try await backend.request(TackyWire.Storage.clearPin())
    }

    /// Add or replace the PIN slot, two-factor with 32 host-held bytes (K1);
    /// on a split store the main tier's too, bound to `mainDeviceKey` (K2).
    func storageSetPin(_ pin: String, deviceKey: Data?, mainDeviceKey: Data? = nil) async throws {
        _ = try await backend.request(TackyWire.Storage.setPin(pin: pin, deviceKey: deviceKey, mainDeviceKey: mainDeviceKey))
    }

    /// The device slot (K1); a split store needs `mainKey` (K2) for the
    /// main tier's device slot beside it.
    func storageSetDeviceKey(_ key: Data, mainKey: Data? = nil) async throws {
        _ = try await backend.request(TackyWire.Storage.setDeviceKey(key: key, mainKey: mainKey))
    }

    func storageSetAutolock(seconds: Int) async throws {
        _ = try await backend.request(TackyWire.Storage.setAutolock(seconds: seconds))
    }

    func storageLock() async throws {
        _ = try await backend.request(TackyWire.Storage.lock())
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
}

// MARK: - Muting, drafts and blocking (NOTIFY.md §2-§4)

extension TackyAPI {
    /// Quiet a chat until `until`: `never`, or seconds from now.
    func chatMute(_ acc: String, jid: String, untilSeconds: Int?) async {
        await backend.tell(TackyWire.Chats.mute(
            acc: acc,
            jid: jid,
            until: untilSeconds.map { JSONValue.number(Double($0)) } ?? JSONValue.string("never")
        ))
    }

    func chatUnmute(_ acc: String, jid: String) async {
        await backend.tell(TackyWire.Chats.unmute(acc: acc, jid: jid))
    }

    /// Set a chat's mute outright (`notify set`); synced to our other devices.
    func notifySet(_ acc: String, chat: String, muted: Bool) async {
        await backend.tell(TackyWire.Notify.set(acc: acc, chat: chat, muted: muted ? "1" : "0"))
    }

    /// Publish the chat's draft for the other devices; an empty text retracts it.
    func chatDraft(_ acc: String, jid: String, text: String) async {
        await backend.tell(TackyWire.Chats.draft(acc: acc, jid: jid, text: text))
    }

    /// `{jid: {text, ts}}`.
    func chatDrafts(_ acc: String) async throws -> [String: (text: String, stamp: String)] {
        var out: [String: (String, String)] = [:]
        for (jid, entry) in try await backend.request(TackyWire.Chats.drafts(acc: acc)).objectValue {
            out[jid] = (entry["text"].stringValue, entry["ts"].stringValue)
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
}

// MARK: - Chats and history

extension TackyAPI {
    func chatList(_ acc: String) async throws -> [ChatEntry] {
        try await backend.request(TackyWire.Chatlist.get(acc: acc)).arrayValue.map(ChatEntry.init)
    }

    func chatPin(_ acc: String, jid: String) async {
        await backend.tell(TackyWire.Chatlist.pin(acc: acc, jid: jid))
    }

    func chatUnpin(_ acc: String, jid: String) async {
        await backend.tell(TackyWire.Chatlist.unpin(acc: acc, jid: jid))
    }

    /// Pin a message for this account, synced to our other devices; answers the chat's pins.
    @discardableResult
    func chatPinMessage(_ acc: String, jid: String, timestamp: Int64) async throws -> [TackyTypes.PinnedMessage] {
        try await backend.call(TackyWire.Chats.pinMessage(acc: acc, jid: jid, timestamp: timestamp))
    }

    @discardableResult
    func chatUnpinMessage(_ acc: String, jid: String, timestamp: Int64) async throws -> [TackyTypes.PinnedMessage] {
        try await backend.call(TackyWire.Chats.unpinMessage(acc: acc, jid: jid, timestamp: timestamp))
    }

    /// Pin a message for everyone in the chat, or unpin it (whoever pinned it); answers the chat's shared pins.
    @discardableResult
    func chatSetSharedPin(_ acc: String, jid: String, id: String, pinned: Bool) async throws -> [TackyTypes.SharedPin] {
        try await backend.call(pinned ? TackyWire.Chats.pinShared(acc: acc, id: id, jid: jid) : TackyWire.Chats.unpinShared(acc: acc, id: id, jid: jid))
    }

    /// The chat's pins for everyone, oldest first; `timestamp` 0 for one not stored here.
    func chatSharedPins(_ acc: String, jid: String) async throws -> [TackyTypes.SharedPin] {
        try await backend.call(TackyWire.Chats.sharedPins(acc: acc, jid: jid))
    }

    /// A chat's pinned messages, in pinning order; `timestamp` 0 for one not stored here.
    func chatPinnedMessages(_ acc: String, jid: String) async throws -> [TackyTypes.PinnedMessage] {
        try await backend.call(TackyWire.Chats.pinnedMessages(acc: acc, jid: jid))
    }

    // The chat list's tags, Telegram's folders (tags.tcl).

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

    /// A request: it answers the stored row's timestamp, the key its
    /// `message New` carries, once the row is stored and the stanza written;
    /// delivery is reported later as `message Status`. A send refused before
    /// anything is stored (a mention out of the body) throws the backend's
    /// words. `replyTo` makes it a XEP-0461 reply, the body stays unquoted.
    /// `mentions`: XEP-0372 references into `body`, code-point offsets (`RoomMentions`); left out when empty.
    @discardableResult
    /// `silent`: the recipient's client announces it with no sound (urn:tacky:silent:0, libtacky 1.1.4).
    func messageSend(_ acc: String, chat: String, body: String, replyToTimestamp: Int64? = nil, mentions: [TackyTypes.Mention] = [], silent: Bool = false, linkPreview: Bool = true, at: Int64? = nil) async throws -> Int64 {
        try await backend.call(TackyWire.Message.send(
            acc: acc, body: body, chat: chat, at: at, linkPreview: linkPreview ? nil : false, mentions: mentions.isEmpty ? nil : mentions, replyToTs: replyToTimestamp, silent: silent ? true : nil
        ))
    }

    func messageEdit(_ acc: String, chat: String, timestamp: Int64, body: String) async {
        await backend.tell(TackyWire.Message.edit(acc: acc, body: body, chat: chat, timestamp: timestamp))
    }

    /// Set, change or remove (`""`) the caption of one of our media rows
    /// (libtacky 1.1.5); the row comes again as `message Edited`. A request,
    /// so a refusal is thrown in the backend's words.
    func messageSetCaption(_ acc: String, chat: String, timestamp: Int64, caption: String) async throws {
        _ = try await backend.request(TackyWire.Message.setCaption(acc: acc, caption: caption, chat: chat, timestamp: timestamp))
    }

    /// The earlier forms of a message, oldest first (`Message.has_history`).
    func messageRevisions(_ acc: String, chat: String, timestamp: Int64) async throws -> [TackyTypes.MessageRevision] {
        try await backend.call(TackyWire.Message.revisions(acc: acc, chat: chat, timestamp: timestamp))
    }

    func messageRetract(_ acc: String, chat: String, timestamp: Int64) async {
        await backend.tell(TackyWire.Message.retract(acc: acc, chat: chat, timestamp: timestamp))
    }

    /// Toggle one emoji on a row; the outcome is `message Reactions`. A
    /// request, not a notify: the backend refuses anything that is not one
    /// emoji (XEP-0444: text, two emoji) and a secret chat's reaction, and
    /// the refusal is its reply, thrown here in its words.
    func messageReact(_ acc: String, chat: String, timestamp: Int64, emoji: String) async throws {
        _ = try await backend.request(TackyWire.Message.react(acc: acc, chat: chat, emoji: emoji, timestamp: timestamp))
    }

    /// Send a failed row again; `plaintext` drops OMEMO for this one send.
    func messageResend(_ acc: String, chat: String, timestamp: Int64, plaintext: Bool = false) async {
        await backend.notify(TackyWire.Message.resend(acc: acc, chat: chat, plaintext: plaintext, timestamp: timestamp))
    }

    func messageRetryUpload(_ acc: String, chat: String, timestamp: Int64) async {
        await backend.tell(TackyWire.Message.retryUpload(acc: acc, chat: chat, timestamp: timestamp))
    }

    /// Several files as one message, an album: each a path the backend
    /// uploads or a url already uploaded, the caption with them. Into an
    /// encrypted chat the backend sends them one by one and the caption
    /// after; either way every row comes back as `message New`.
    func messageSendAlbum(_ acc: String, chat: String, files: [TackyTypes.AlbumFile], caption: String = "") async {
        await backend.tell(TackyWire.Message.sendAlbum(acc: acc, chat: chat, files: files, caption: caption))
    }

    /// Delete rows from this device only (by their row ids); `message Deleted` follows.
    func messageDelete(_ acc: String, chat: String, ids: [String]) async throws {
        _ = try await backend.request(TackyWire.Message.delete(acc: acc, chat: chat, ids: ids))
    }

    /// Forward from the backend's own row; the copy arrives as a `New` in `to`.
    func messageForward(_ acc: String, chat: String, timestamp: Int64, to: String) async {
        await backend.tell(TackyWire.Message.forward(acc: acc, chat: chat, to: to, timestamp: timestamp))
    }

    func messageMarkOwnRead(_ acc: String, chat: String, timestamp: Int64) async {
        await backend.tell(TackyWire.Message.markOwnRead(acc: acc, chat: chat, timestamp: timestamp))
    }

    /// The XEP-0333 `displayed` marker (and XEP-0490 for the other devices); 1:1 only.
    func messageMarkDisplayed(_ acc: String, chat: String, timestamp: Int64) async {
        await backend.tell(TackyWire.Message.markDisplayed(acc: acc, chat: chat, timestamp: timestamp))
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
        caption: String = ""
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
            size: size.map { JSONValue.number(Double($0)) } ?? JSONValue.string(""),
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
}

// MARK: - Calls history

extension TackyAPI {
    /// Rows whose `content.type == "call"`, newest first.
    func callsHistory(_ acc: String, limit: Int = 50, before: Int64? = nil) async throws -> [TackyMessage] {
        try await backend.request(TackyWire.Calls.history(acc: acc, before: before, limit: limit)).arrayValue.map(TackyMessage.init)
    }

    /// Take one ended call off the history (the row stays in its chat).
    func callsHide(_ acc: String, chat: String, timestamp: Int64) async throws {
        _ = try await backend.request(TackyWire.Calls.hide(acc: acc, chat: chat, timestamp: timestamp))
    }
}

// MARK: - Roster, presence, names

extension TackyAPI {
    func rosterGet(_ acc: String) async throws -> [RosterItem] {
        try await backend.request(TackyWire.Roster.get(acc: acc)).arrayValue.map(RosterItem.init)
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

    /// XEP-0012: how long ago the contact was last online, as their server
    /// answers (libtacky 1.1.5); throws its refusal.
    func rosterLastActivity(_ acc: String, jid: String) async throws -> TackyTypes.LastActivity {
        try await backend.call(TackyWire.Roster.lastActivity(acc: acc, jid: jid))
    }

    func presenceGet(_ acc: String, jid: String) async throws -> TackyPresence {
        TackyPresence(try await backend.request(TackyWire.Presence.get(acc: acc, jid: jid)))
    }

    /// Our own presence as last set: `show`, `status`, `priority`. The
    /// backend keeps it in the account's settings and sends it at every bind.
    func presenceOwn(_ acc: String) async throws -> JSONValue {
        try await backend.request(TackyWire.Presence.own(acc: acc))
    }

    /// Set our presence (`available`, `chat`, `away`, `xa`, `dnd`) and its
    /// text; `""` clears the text. Kept across restarts; sent now when the
    /// stream is up, at the next bind otherwise.
    /// Our one status (XEP-0107 mood, mirrored into every device's presence) as "EMOJI TEXT".
    func oneStatus(_ acc: String) async throws -> String {
        let status = try await backend.call(TackyWire.Status.get(acc: acc, jid: acc))
        return [status.emoji, status.text].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Set our one status for every device; "" takes it back. libtacky splits a leading emoji off the words.
    func setOneStatus(_ acc: String, _ text: String) async throws {
        _ = try await backend.request(text.isEmpty ? TackyWire.Status.clear(acc: acc) : TackyWire.Status.set(acc: acc, text: text))
    }

    func presenceSet(_ acc: String, show: String = "available", status: String) async throws {
        _ = try await backend.request(TackyWire.Presence.set(acc: acc, show: show, status: status))
    }

    func nickGet(_ acc: String, jid: String) async throws -> String {
        try await backend.request(TackyWire.Nick.get(acc: acc, jid: jid)).stringValue
    }

    /// A request: a save is done when this replies.
    func nickSet(_ acc: String, nick: String) async throws {
        _ = try await backend.request(TackyWire.Nick.set(acc: acc, nick: nick))
    }

    /// Their public vCard: the schema's VcardCard, the card's common fields
    /// with `email` and `tel` as lists, of which the app reads the four name
    /// fields (`fn`, `given`, `family`, `nickname`).
    func vcardFetch(_ acc: String, jid: String) async throws -> VCardInfo {
        VCardInfo(card: try await backend.call(TackyWire.Vcard.fetch(acc: acc, jid: jid)))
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

// MARK: - Avatars

extension TackyAPI {
    /// Keep this JID's avatar current and push its hash as `avatar Update`,
    /// including one the backend already holds: the first read.
    func avatarVisible(_ acc: String, jid: String) async {
        await backend.notify(TackyWire.Avatar.visible(acc: acc, jid: jid))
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

    func omemoIsEnabled(_ acc: String, jid: String) async throws -> Bool {
        try await backend.request(TackyWire.Omemo.isEnabled(acc: acc, jid: jid)).boolValue
    }

    /// What OMEMO can do in a room, by its bare JID; `omemo RoomStatus` follows each change.
    func omemoRoomStatus(_ acc: String, jid: String) async throws -> TackyTypes.OmemoRoomStatus {
        try await backend.call(TackyWire.Omemo.roomStatus(acc: acc, jid: jid))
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

    /// `trusted`, `untrusted`, `undecided`; one notify per device.
    func omemoTrust(_ acc: String, jid: String, device: Int, state: String) async {
        await backend.tell(TackyWire.Omemo.trust(acc: acc, device: device, jid: jid, state: state))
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
}

// MARK: - Registration (XEP-0077, keyed by a client-chosen token)

extension TackyAPI {
    func registerConnect(token: String, host: String, port: Int? = nil, url: String? = nil) async {
        await backend.notify(TackyWire.Register.connect(host: host, port: port, token: token, url: url))
    }

    func registerForm(token: String) async throws -> DataForm {
        DataForm(try await backend.request(TackyWire.Register.form(token: token)))
    }

    /// A CAPTCHA's bytes, once `register MediaReady` has named the field.
    func registerMedia(token: String, variable: String) async throws -> Data {
        guard let data = try await backend.request(TackyWire.Register.media(`var`: variable, token: token)).base64Data else {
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

    /// `captcha` or `pow`, among what the `Form` event offered.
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

    // The remote media engine's four reports, in reply to `calls
    // MediaOpen`/`MediaRemote`/`MediaCandidate`/`MediaClose`; notifies,
    // which the backend turns into Jingle. The strings are the peer
    // connection's own.

    // The data channel's three reports (JINGLE-FT.md §2.3), for a peer
    // connection the backend opened with `data 1`: it carries a file.
}

// MARK: - Settings and log

extension TackyAPI {
    func settingSet(_ key: String, value: String, acc: String? = nil) async {
        await backend.notify(TackyWire.Setting.set(key: key, value: value, acc: acc))
    }

    /// `verbose`, `debug`, `info`, `warning`, `error`, `fatal`, `none`.
    func logSetLevel(_ level: String) async {
        await backend.tell(TackyWire.Log.setLevel(level: level))
    }

// swiftlint:disable:next file_length
}
