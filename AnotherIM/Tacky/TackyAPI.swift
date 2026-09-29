import Foundation

/// A typed face on the JSON protocol: one method per backend method, named
/// as another-im-web's `protocol/api.ts` names it, sending the frames byte
/// for byte as the Qt client does (`another-tacky/tests/taco/qt_surface.tcl`)
/// plus the ones the iOS port added (porting guide §O).
///
/// Two rules of README.md §4.5 are encoded here rather than left to callers:
/// the account key is **`acc`**, never `jid`; and everything under `message`
/// keys the conversation as **`chat`**. A notify returns nothing and nothing
/// is awaited; a request answers or throws `TackyError`.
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
        try await backend.request("account", "list", enabledOnly ? ["enabled": 1] : [:]).stringArray
    }

    func accountGet(_ acc: String) async throws -> AccountInfo {
        AccountInfo(try await backend.request("account", "get", ["acc": .string(acc)]))
    }

    func accountExists(_ acc: String) async throws -> Bool {
        try await backend.request("account", "exists", ["acc": .string(acc)]).boolValue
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
        await backend.notify("account", "add", TackyArgs.compact([
            ("acc", .string(acc)),
            ("password", password.map(JSONValue.string)),
            ("host", host.map(JSONValue.string)),
            ("port", port.map { .number(Double($0)) }),
            ("tls", tls.map(JSONValue.string)),
            ("websocket_url", websocketURL.map(JSONValue.string))
        ]))
    }

    /// Change stored settings of an existing account; `""` clears a column.
    func accountSet(_ acc: String, password: String? = nil, websocketURL: String? = nil, host: String? = nil, port: String? = nil, tls: String? = nil) async {
        await backend.notify("account", "set", TackyArgs.compact([
            ("acc", .string(acc)),
            ("password", password.map(JSONValue.string)),
            ("websocket_url", websocketURL.map(JSONValue.string)),
            ("host", host.map(JSONValue.string)),
            ("port", port.map(JSONValue.string)),
            ("tls", tls.map(JSONValue.string))
        ]))
    }

    func accountEnable(_ acc: String) async {
        await backend.notify("account", "enable", ["acc": .string(acc)])
    }

    func accountDisable(_ acc: String) async {
        await backend.notify("account", "disable", ["acc": .string(acc)])
    }

    func accountRemove(_ acc: String) async {
        await backend.notify("account", "remove", ["acc": .string(acc)])
    }

    /// XEP-0077 change at the server. A request, so the outcome comes back.
    func accountChangePassword(_ acc: String, password: String) async throws {
        _ = try await backend.request("account", "changePassword", ["acc": .string(acc), "password": .string(password)])
    }

    /// XEP-0077 `<remove/>` at the server; then `accountRemove`.
    func accountUnregister(_ acc: String) async throws {
        _ = try await backend.request("account", "unregister", ["acc": .string(acc)])
    }

    /// A token another device can sign in with (XEP-0484 FAST): the reply
    /// takes as long as a connect and its `uri` is what the QR code shows.
    func accountLinkDevice(_ acc: String) async throws -> DeviceLink {
        DeviceLink(try await backend.request("account", "linkDevice", ["acc": .string(acc)]))
    }

    /// The other side: add the account an `xmpp:…?login` URI names; answers
    /// the bare JID, which the caller then enables.
    func accountAddFromUri(_ uri: String) async throws -> String {
        try await backend.request("account", "addFromUri", ["uri": .string(uri)]).stringValue
    }
}

// MARK: - Connection lifecycle

extension TackyAPI {
    /// Ask the session to repeat its last `State` or `ConnError` event.
    func connPull(_ acc: String, event: String = "State") async {
        await backend.notify("conn", "pull", ["acc": .string(acc), "event": .string(event)])
    }

    /// Drop the socket without a footer so the server keeps the session
    /// (XEP-0198 hibernation); every live account when `acc` is nil.
    func connSuspend(_ acc: String? = nil) async {
        await backend.notify("conn", "suspend", TackyArgs.compact([("acc", acc.map(JSONValue.string))]))
    }

    func connResume(_ acc: String? = nil) async {
        await backend.notify("conn", "resume", TackyArgs.compact([("acc", acc.map(JSONValue.string))]))
    }

    /// XEP-0352: `active` false a moment before going to the background.
    func connSetActive(_ active: Bool, acc: String? = nil) async {
        await backend.notify("conn", "setActive", TackyArgs.compact([
            ("active", .number(active ? 1 : 0)),
            ("acc", acc.map(JSONValue.string))
        ]))
    }

    /// A reconnect that is waiting out its backoff dials now; a live
    /// connection is probed with an `<r/>`.
    func connNetworkChanged(_ acc: String? = nil) async {
        await backend.notify("conn", "networkChanged", TackyArgs.compact([("acc", acc.map(JSONValue.string))]))
    }
}

// MARK: - Storage

extension TackyAPI {
    func storageStatus() async throws -> StorageStatus {
        StorageStatus(wire: try await backend.request("storage", "status").stringValue)
    }

    func storageLockInfo() async throws -> StorageLockInfo {
        // `info` on the wire (storage.tcl routes it to lockInfo, a name snit
        // keeps for itself); only `storage/info` has a reply schema, and any
        // other spelling brings the dict back as one JSON string.
        StorageLockInfo(try await backend.request("storage", "info"))
    }

    /// Open a locked store with the PIN slot; `deviceKey` (32 bytes) when the
    /// slot was bound to the device. Rejects with the backend's words.
    func storageUnlock(pin: String, deviceKey: Data?) async throws {
        _ = try await backend.request("storage", "unlock", TackyArgs.compact([
            ("pin", .string(pin)),
            ("deviceKey", deviceKey.map { .string($0.base64EncodedString()) })
        ]))
    }

    func storageUnlock(passphrase: String) async throws {
        _ = try await backend.request("storage", "unlock", ["passphrase": .string(passphrase)])
    }

    /// Open the store with the device slot alone (a Keychain key behind biometrics).
    func storageUnlock(deviceKey: Data) async throws {
        _ = try await backend.request("storage", "unlock", ["key": .string(deviceKey.base64EncodedString())])
    }

    /// Encrypt a plaintext store now, under this passphrase (the first
    /// secret; a PIN is added with `storageSetPin`).
    func storageEncrypt(passphrase: String) async throws {
        _ = try await backend.request("storage", "encrypt", ["passphrase": .string(passphrase)])
    }

    /// Encrypt a plaintext store with a PIN as its first (and only) slot; a
    /// device key is bound to it afterwards with `storageSetPin`.
    func storageEncrypt(pin: String) async throws {
        _ = try await backend.request("storage", "encrypt", ["pin": .string(pin)])
    }

    /// Add or replace the PIN slot, two-factor with 32 host-held bytes.
    func storageSetPin(_ pin: String, deviceKey: Data?) async throws {
        _ = try await backend.request("storage", "setPin", TackyArgs.compact([
            ("pin", .string(pin)),
            ("deviceKey", deviceKey.map { .string($0.base64EncodedString()) })
        ]))
    }

    func storageClearPin() async throws {
        _ = try await backend.request("storage", "clearPin")
    }

    func storageSetDeviceKey(_ key: Data) async throws {
        _ = try await backend.request("storage", "setDeviceKey", ["key": .string(key.base64EncodedString())])
    }

    func storageClearDeviceKey() async throws {
        _ = try await backend.request("storage", "clearDeviceKey")
    }

    func storageSetAutolock(seconds: Int) async throws {
        _ = try await backend.request("storage", "setAutolock", ["seconds": .number(Double(seconds))])
    }

    func storageLock() async throws {
        _ = try await backend.request("storage", "lock")
    }

    /// Reset the inactivity timer for a tap that caused no request.
    func storageTouch() async {
        await backend.notify("storage", "touch")
    }

    func storageRequestEncrypt() async throws {
        _ = try await backend.request("storage", "requestEncrypt")
    }

    func storageRequestDecrypt() async throws {
        _ = try await backend.request("storage", "requestDecrypt")
    }

    func storageCancelPending() async throws {
        _ = try await backend.request("storage", "cancelPending")
    }

    func storageDecrypt() async throws {
        _ = try await backend.request("storage", "decrypt")
    }

    /// Write the install as a XEP-0227 document (`sealed` `.aimbak` under
    /// `passphrase`, or `plain` `.xml`).
    func storageExport(path: String, passphrase: String, format: String = "sealed", passwords: Bool = true) async throws -> JSONValue {
        var args: TackyArgs = ["path": .string(path), "format": .string(format)]
        if format == "sealed" { args["passphrase"] = .string(passphrase) }
        if !passwords { args["passwords"] = .bool(false) }
        return try await backend.request("storage", "export", args)
    }

    func storageInspectBackup(path: String) async throws -> JSONValue {
        try await backend.request("storage", "inspectBackup", ["path": .string(path)])
    }

    func storageImport(path: String, passphrase: String, pin: String = "") async throws -> JSONValue {
        var args: TackyArgs = ["path": .string(path), "passphrase": .string(passphrase)]
        if !pin.isEmpty { args["pin"] = .string(pin) }
        return try await backend.request("storage", "import", args)
    }
}

// MARK: - Muting, drafts and blocking (NOTIFY.md §2-§4)

extension TackyAPI {
    /// Quiet a chat until `until`: `never`, or seconds from now.
    func chatMute(_ acc: String, jid: String, untilSeconds: Int?) async {
        await backend.notify("chats", "mute", [
            "acc": .string(acc),
            "jid": .string(jid),
            "until": untilSeconds.map { .number(Double($0)) } ?? .string("never")
        ])
    }

    func chatUnmute(_ acc: String, jid: String) async {
        await backend.notify("chats", "unmute", ["acc": .string(acc), "jid": .string(jid)])
    }

    /// Publish the chat's draft for the other devices; an empty text retracts it.
    func chatDraft(_ acc: String, jid: String, text: String) async {
        await backend.notify("chats", "draft", ["acc": .string(acc), "jid": .string(jid), "text": .string(text)])
    }

    /// `{jid: {text, ts}}`.
    func chatDrafts(_ acc: String) async throws -> [String: (text: String, stamp: String)] {
        var out: [String: (String, String)] = [:]
        for (jid, entry) in try await backend.request("chats", "drafts", ["acc": .string(acc)]).objectValue {
            out[jid] = (entry["text"].stringValue, entry["ts"].stringValue)
        }
        return out
    }

    func blockingSupported(_ acc: String) async throws -> Bool {
        try await backend.request("blocking", "supported", ["acc": .string(acc)]).boolValue
    }

    func blockingList(_ acc: String) async throws -> [String] {
        try await backend.request("blocking", "list", ["acc": .string(acc)]).stringArray
    }

    /// Requests: blocking.tcl answers when the server has (XEP-0191), so a
    /// refusal reaches the screen, as the FFI app's operation results did.
    func block(_ acc: String, jids: [String]) async throws {
        _ = try await backend.request("blocking", "block", ["acc": .string(acc), "jid": JSONValue(jids)])
    }

    func unblock(_ acc: String, jids: [String]) async throws {
        _ = try await backend.request("blocking", "unblock", ["acc": .string(acc), "jid": JSONValue(jids)])
    }

    func unblockAll(_ acc: String) async throws {
        _ = try await backend.request("blocking", "unblockAll", ["acc": .string(acc)])
    }
}

// MARK: - Chats and history

extension TackyAPI {
    func chatList(_ acc: String) async throws -> [ChatEntry] {
        try await backend.request("chatlist", "get", ["acc": .string(acc)]).arrayValue.map(ChatEntry.init)
    }

    func chatPin(_ acc: String, jid: String) async {
        await backend.notify("chatlist", "pin", ["acc": .string(acc), "jid": .string(jid)])
    }

    func chatUnpin(_ acc: String, jid: String) async {
        await backend.notify("chatlist", "unpin", ["acc": .string(acc), "jid": .string(jid)])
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
        try await backend.request("message", "history", TackyArgs.compact([
            ("acc", .string(acc)),
            ("chat", .string(chat)),
            ("limit", .number(Double(limit))),
            ("tag", .string(tag)),
            ("before", before.map { .number(Double($0)) }),
            ("after", after.map { .number(Double($0)) })
        ])).arrayValue.map(TackyMessage.init)
    }

    func messageGoto(_ acc: String, chat: String, date: Int64, limit: Int = 50, tag: String, source: String = "local") async throws -> GotoResult {
        GotoResult(try await backend.request("message", "goto", [
            "acc": .string(acc), "chat": .string(chat), "date": .number(Double(date)),
            "limit": .number(Double(limit)), "tag": .string(tag), "source": .string(source)
        ]))
    }

    func messageGotoReply(_ acc: String, chat: String, replyID: String, replyTo: String, limit: Int = 50, tag: String) async throws -> GotoResult {
        GotoResult(try await backend.request("message", "gotoReply", [
            "acc": .string(acc), "chat": .string(chat), "reply_id": .string(replyID), "reply_to": .string(replyTo),
            "limit": .number(Double(limit)), "tag": .string(tag)
        ]))
    }

    func messageSearch(_ acc: String, chat: String?, query: String, limit: Int = 30, tag: String, source: String = "local", before: Int64? = nil, beforeChatJID: String? = nil) async throws -> SearchPage {
        SearchPage(try await backend.request("message", "search", TackyArgs.compact([
            ("acc", .string(acc)),
            ("chat", chat.map(JSONValue.string)),
            ("query", .string(query)),
            ("limit", .number(Double(limit))),
            ("tag", .string(tag)),
            ("source", .string(source)),
            ("before", before.map { .number(Double($0)) }),
            ("before_chat_jid", beforeChatJID.map(JSONValue.string))
        ])))
    }

    /// Drop a pending history/goto/search callback by its tag.
    func messageCancel(_ acc: String, tag: String) async {
        await backend.notify("message", "cancel", ["acc": .string(acc), "tag": .string(tag)])
    }

    func messageRawXML(_ acc: String, chat: String, timestamp: Int64) async throws -> String {
        try await backend.request("message", "rawxml", ["acc": .string(acc), "chat": .string(chat), "timestamp": .number(Double(timestamp))]).stringValue
    }

    /// A notify: delivery is reported later as `message Status`; `replyTo`
    /// makes it a XEP-0461 reply, the body stays unquoted.
    func messageSend(_ acc: String, chat: String, body: String, replyToTimestamp: Int64? = nil) async {
        await backend.notify("message", "send", TackyArgs.compact([
            ("acc", .string(acc)),
            ("chat", .string(chat)),
            ("body", .string(body)),
            ("reply_to_ts", replyToTimestamp.map { .number(Double($0)) })
        ]))
    }

    func messageEdit(_ acc: String, chat: String, timestamp: Int64, body: String) async {
        await backend.notify("message", "edit", ["acc": .string(acc), "chat": .string(chat), "timestamp": .number(Double(timestamp)), "body": .string(body)])
    }

    func messageRetract(_ acc: String, chat: String, timestamp: Int64) async {
        await backend.notify("message", "retract", ["acc": .string(acc), "chat": .string(chat), "timestamp": .number(Double(timestamp))])
    }

    /// Toggle one emoji on a row; the outcome is `message Reactions`.
    func messageReact(_ acc: String, chat: String, timestamp: Int64, emoji: String) async {
        await backend.notify("message", "react", ["acc": .string(acc), "chat": .string(chat), "timestamp": .number(Double(timestamp)), "emoji": .string(emoji)])
    }

    func messageReactClear(_ acc: String, chat: String, timestamp: Int64) async {
        await backend.notify("message", "reactClear", ["acc": .string(acc), "chat": .string(chat), "timestamp": .number(Double(timestamp))])
    }

    /// Send a failed row again; `plaintext` drops OMEMO for this one send.
    func messageResend(_ acc: String, chat: String, timestamp: Int64, plaintext: Bool = false) async {
        await backend.notify("message", "resend", ["acc": .string(acc), "chat": .string(chat), "timestamp": .number(Double(timestamp)), "plaintext": .number(plaintext ? 1 : 0)])
    }

    func messageRetryUpload(_ acc: String, chat: String, timestamp: Int64) async {
        await backend.notify("message", "retryUpload", ["acc": .string(acc), "chat": .string(chat), "timestamp": .number(Double(timestamp))])
    }

    /// Forward from the backend's own row; the copy arrives as a `New` in `to`.
    func messageForward(_ acc: String, chat: String, timestamp: Int64, to: String) async {
        await backend.notify("message", "forward", ["acc": .string(acc), "chat": .string(chat), "timestamp": .number(Double(timestamp)), "to": .string(to)])
    }

    func messageMarkOwnRead(_ acc: String, chat: String, timestamp: Int64) async {
        await backend.notify("message", "markOwnRead", ["acc": .string(acc), "chat": .string(chat), "timestamp": .number(Double(timestamp))])
    }

    /// The XEP-0333 `displayed` marker (and XEP-0490 for the other devices); 1:1 only.
    func messageMarkDisplayed(_ acc: String, chat: String, timestamp: Int64) async {
        await backend.notify("message", "markDisplayed", ["acc": .string(acc), "chat": .string(chat), "timestamp": .number(Double(timestamp))])
    }

    /// XEP-0085: `active`, `composing`, `paused`, `inactive`, `gone`.
    func messageChatState(_ acc: String, chat: String, state: String) async {
        await backend.notify("message", "chatState", ["acc": .string(acc), "chat": .string(chat), "state": .string(state)])
    }

    /// Rows removed; events `message Cleared` and `chatlist Changed`.
    func messageClearHistory(_ acc: String, chat: String? = nil) async throws {
        _ = try await backend.request("message", "clearHistory", TackyArgs.compact([
            ("acc", .string(acc)),
            ("chat", chat.map(JSONValue.string))
        ]))
    }

    /// A XEP-0363 slot for a file this client uploads itself; `size` is the
    /// plaintext size, the backend adds the GCM tag when it says `encrypt`.
    func messageUploadSlot(_ acc: String, chat: String, name: String, size: Int64, mime: String) async throws -> UploadSlot {
        UploadSlot(try await backend.request("message", "uploadSlot", [
            "acc": .string(acc), "chat": .string(chat), "name": .string(name), "size": .number(Double(size)), "mime": .string(mime)
        ]))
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
        webxdc: Bool = false
    ) async {
        var args: TackyArgs = [
            "acc": .string(acc), "chat": .string(chat), "url": .string(url), "name": .string(name),
            "size": size.map { .number(Double($0)) } ?? .string(""), "mime": .string(mime), "thumb": .string(thumb),
            "thumb-width": .number(Double(thumbWidth)), "thumb-height": .number(Double(thumbHeight))
        ]
        if let kind {
            args["kind"] = .string(kind)
            args["duration"] = .number(Double(durationMilliseconds))
        }
        if webxdc { args["webxdc"] = .number(1) }
        await backend.notify("message", "sendFile", args)
    }

    /// MEDIA.md §5.1: the chat's media rows of one kind, newest first.
    func messageMedia(_ acc: String, chat: String, kind: String, limit: Int = 60, before: Int64? = nil) async throws -> [TackyMessage] {
        try await backend.request("message", "media", TackyArgs.compact([
            ("acc", .string(acc)), ("chat", .string(chat)), ("kind", .string(kind)),
            ("limit", .number(Double(limit))), ("before", before.map { .number(Double($0)) })
        ])).arrayValue.map(TackyMessage.init)
    }

    func messageMediaCounts(_ acc: String, chat: String) async throws -> [String: Int] {
        try await backend.request("message", "mediaCounts", ["acc": .string(acc), "chat": .string(chat)]).objectValue.mapValues(\.intValue)
    }

    /// `{from_jid: name}` for everyone who has written in a chat.
    func authorGet(_ acc: String, chat: String) async throws -> [String: String] {
        try await backend.request("author", "get", ["acc": .string(acc), "chat": .string(chat)]).objectValue.mapValues(\.stringValue)
    }
}

// MARK: - Calls history

extension TackyAPI {
    /// Rows whose `content.type == "call"`, newest first.
    func callsHistory(_ acc: String, limit: Int = 50, before: Int64? = nil) async throws -> [TackyMessage] {
        try await backend.request("calls", "history", TackyArgs.compact([
            ("acc", .string(acc)), ("limit", .number(Double(limit))), ("before", before.map { .number(Double($0)) })
        ])).arrayValue.map(TackyMessage.init)
    }

    /// Take one ended call off the history (the row stays in its chat).
    func callsHide(_ acc: String, chat: String, timestamp: Int64) async throws {
        _ = try await backend.request("calls", "hide", ["acc": .string(acc), "chat": .string(chat), "timestamp": .number(Double(timestamp))])
    }
}

// MARK: - Roster, presence, names

extension TackyAPI {
    func rosterRequest(_ acc: String) async {
        await backend.notify("roster", "request", ["acc": .string(acc)])
    }

    func rosterGet(_ acc: String) async throws -> [RosterItem] {
        try await backend.request("roster", "get", ["acc": .string(acc)]).arrayValue.map(RosterItem.init)
    }

    /// Add and ask for their presence; leave `name` out when empty.
    func rosterAdd(_ acc: String, jid: String, name: String? = nil) async {
        await backend.notify("roster", "add", TackyArgs.compact([
            ("acc", .string(acc)), ("jid", .string(jid)),
            ("name", name.flatMap { $0.isEmpty ? nil : .string($0) })
        ]))
    }

    func rosterRename(_ acc: String, jid: String, name: String) async {
        await backend.notify("roster", "item", ["acc": .string(acc), "jid": .string(jid), "name": .string(name)])
    }

    func rosterRemove(_ acc: String, jid: String) async {
        await backend.notify("roster", "remove", ["acc": .string(acc), "jid": .string(jid)])
    }

    func rosterApprove(_ acc: String, jid: String) async {
        await backend.notify("roster", "approve", ["acc": .string(acc), "jid": .string(jid)])
    }

    func rosterDeny(_ acc: String, jid: String) async {
        await backend.notify("roster", "deny", ["acc": .string(acc), "jid": .string(jid)])
    }

    /// Withdraw our request, or stop receiving their presence (`unsubscribe`).
    func rosterUnsubscribe(_ acc: String, jid: String) async {
        await backend.notify("roster", "unsubscribe", ["acc": .string(acc), "jid": .string(jid)])
    }

    /// XEP-0379: a one-time `xmpp:` URI to hand someone in person.
    func rosterInvite(_ acc: String) async throws -> String {
        try await backend.request("roster", "invite", ["acc": .string(acc)]).stringValue
    }

    /// Accept an invitation link; answers the bare JID.
    func rosterAcceptInvite(_ acc: String, uri: String) async throws -> String {
        try await backend.request("roster", "acceptInvite", ["acc": .string(acc), "uri": .string(uri)]).stringValue
    }

    func presenceGet(_ acc: String, jid: String) async throws -> TackyPresence {
        TackyPresence(try await backend.request("presence", "get", ["acc": .string(acc), "jid": .string(jid)]))
    }

    func presenceResources(_ acc: String, jid: String) async throws -> [String: TackyPresence] {
        try await backend.request("presence", "resources", ["acc": .string(acc), "jid": .string(jid)]).objectValue.mapValues(TackyPresence.init)
    }

    /// Our own presence as last set: `show`, `status`, `priority`. The
    /// backend keeps it in the account's settings and sends it at every bind.
    func presenceOwn(_ acc: String) async throws -> JSONValue {
        try await backend.request("presence", "own", ["acc": .string(acc)])
    }

    /// Set our presence (`available`, `chat`, `away`, `xa`, `dnd`) and its
    /// text; `""` clears the text. Kept across restarts; sent now when the
    /// stream is up, at the next bind otherwise.
    func presenceSet(_ acc: String, show: String = "available", status: String) async throws {
        _ = try await backend.request("presence", "set", ["acc": .string(acc), "show": .string(show), "status": .string(status)])
    }

    func presenceIsOnline(_ acc: String, jid: String) async throws -> Bool {
        try await backend.request("presence", "isOnline", ["acc": .string(acc), "jid": .string(jid)]).boolValue
    }

    func nickGet(_ acc: String, jid: String) async throws -> String {
        try await backend.request("nick", "get", ["acc": .string(acc), "jid": .string(jid)]).stringValue
    }

    /// A request: a save is done when this replies.
    func nickSet(_ acc: String, nick: String) async throws {
        _ = try await backend.request("nick", "set", ["acc": .string(acc), "nick": .string(nick)])
    }

    func nickPublish(_ acc: String, nick: String) async throws {
        _ = try await backend.request("nick", "publish", ["acc": .string(acc), "nick": .string(nick)])
    }

    /// Their public vCard: `{fn, given, family, nickname}`.
    func vcardFetch(_ acc: String, jid: String) async throws -> VCardInfo {
        VCardInfo(try await backend.request("vcard", "fetch", ["acc": .string(acc), "jid": .string(jid)]))
    }

    /// The account's own cached vCard (`fetched` false before the first
    /// fetch). vcard.tcl's `get` has no `-jid`: a contact's card is `vcardFetch`.
    func vcardOwn(_ acc: String) async throws -> VCardInfo {
        VCardInfo(try await backend.request("vcard", "get", ["acc": .string(acc)]))
    }

    func vcardSetName(_ acc: String, fullName: String, given: String, family: String, nickname: String) async throws {
        _ = try await backend.request("vcard", "setName", [
            "acc": .string(acc), "fn": .string(fullName), "given": .string(given), "family": .string(family), "nickname": .string(nickname)
        ])
    }

    func vcardClearName(_ acc: String) async throws {
        _ = try await backend.request("vcard", "clearName", ["acc": .string(acc)])
    }
}

// MARK: - Avatars

extension TackyAPI {
    /// Keep this JID's avatar current and push its hash as `avatar Update`,
    /// including one the backend already holds: the first read.
    func avatarVisible(_ acc: String, jid: String) async {
        await backend.notify("avatar", "visible", ["acc": .string(acc), "jid": .string(jid)])
    }

    func avatarRefresh(_ acc: String, jid: String) async {
        await backend.notify("avatar", "refresh", ["acc": .string(acc), "jid": .string(jid)])
    }

    /// The published bytes, addressed by the hash an `avatar Update` carried; never resized.
    func avatarData(_ acc: String, hash: String) async throws -> Data {
        guard let data = try await backend.request("avatar", "data", ["acc": .string(acc), "hash": .string(hash)]).base64Data else {
            throw TackyError.badReply("avatar data is not base64")
        }
        return data
    }

    /// Publish this account's own picture (XEP-0084); the new one arrives as an `avatar Update`.
    func avatarPublish(_ acc: String, data: Data, type: String = "image/png", width: Int, height: Int) async throws {
        _ = try await backend.request("avatar", "publish", [
            "acc": .string(acc), "data": .string(data.base64EncodedString()), "type": .string(type),
            "width": .number(Double(width)), "height": .number(Double(height))
        ])
    }

    func avatarDisable(_ acc: String) async throws {
        _ = try await backend.request("avatar", "disable", ["acc": .string(acc)])
    }
}

// MARK: - OMEMO

extension TackyAPI {
    func omemoTrustList(_ acc: String, jid: String) async throws -> [OmemoTrustRow] {
        try await backend.request("omemo", "trustList", ["acc": .string(acc), "jid": .string(jid)]).arrayValue.map(OmemoTrustRow.init)
    }

    /// A notify; the outcome is `omemo Enabled`.
    func omemoSetEnabled(_ acc: String, jid: String, enabled: Bool) async {
        await backend.notify("omemo", "setEnabled", ["acc": .string(acc), "jid": .string(jid), "value": .number(enabled ? 1 : 0)])
    }

    func omemoIsEnabled(_ acc: String, jid: String) async throws -> Bool {
        try await backend.request("omemo", "isEnabled", ["acc": .string(acc), "jid": .string(jid)]).boolValue
    }

    func omemoSetDeviceLabel(_ acc: String, label: String) async {
        await backend.notify("omemo", "setDeviceLabel", ["acc": .string(acc), "label": .string(label)])
    }

    func omemoSetBlindTrust(_ acc: String, enabled: Bool) async {
        await backend.notify("omemo", "setBlindTrust", ["acc": .string(acc), "value": .number(enabled ? 1 : 0)])
    }

    func omemoBlindTrust(_ acc: String) async throws -> Bool {
        try await backend.request("omemo", "blindTrust", ["acc": .string(acc)]).boolValue
    }

    func omemoOwnFingerprint(_ acc: String) async throws -> String {
        try await backend.request("omemo", "own_fingerprint", ["acc": .string(acc)]).stringValue
    }

    func omemoDeviceID(_ acc: String) async throws -> Int {
        try await backend.request("omemo", "device_id", ["acc": .string(acc)]).intValue
    }

    /// `trusted`, `untrusted`, `undecided`; one notify per device.
    func omemoTrust(_ acc: String, jid: String, device: Int, state: String) async {
        await backend.notify("omemo", "trust", ["acc": .string(acc), "jid": .string(jid), "device": .number(Double(device)), "state": .string(state)])
    }

    /// Fetch the peer's keys ahead of the first send; notify only.
    func omemoPrepareChat(_ acc: String, jid: String) async {
        await backend.notify("omemo", "prepareChat", ["acc": .string(acc), "jid": .string(jid)])
    }

    /// Re-key every known device of the peer now (a fresh bundle and a key
    /// transport each); trust is untouched. Replies with how many; refused
    /// while no device of the peer is known.
    @discardableResult
    func omemoResetSessions(_ acc: String, jid: String) async throws -> Int {
        try await backend.request("omemo", "resetSessions", ["acc": .string(acc), "jid": .string(jid)]).intValue
    }

    /// Re-emit the trust list, the enabled state and blind trust, for a screen
    /// that attaches. The backend's `pull` repeats one event per call and
    /// needs its name (omemo.tcl), so this is three frames.
    func omemoPull(_ acc: String, jid: String) async {
        for event in ["TrustList", "Enabled", "BlindTrust"] {
            await backend.notify("omemo", "pull", ["acc": .string(acc), "jid": .string(jid), "event": .string(event)])
        }
    }
}

// MARK: - Registration (XEP-0077, keyed by a client-chosen token)

extension TackyAPI {
    func registerConnect(token: String, host: String, port: Int? = nil, url: String? = nil) async {
        await backend.notify("register", "connect", TackyArgs.compact([
            ("token", .string(token)), ("host", .string(host)),
            ("port", port.map { .number(Double($0)) }), ("url", url.map(JSONValue.string))
        ]))
    }

    func registerForm(token: String) async throws -> DataForm {
        DataForm(try await backend.request("register", "form", ["token": .string(token)]))
    }

    /// A CAPTCHA's bytes, once `register MediaReady` has named the field.
    func registerMedia(token: String, variable: String) async throws -> Data {
        guard let data = try await backend.request("register", "media", ["token": .string(token), "var": .string(variable)]).base64Data else {
            throw TackyError.badReply("registration media is not base64")
        }
        return data
    }

    /// A string per field, a list for a `*-multi` one; the verdict is `Success` or `Error`.
    func registerSubmit(token: String, values: [String: JSONValue]) async {
        await backend.notify("register", "submit", ["token": .string(token), "values": .object(values)])
    }

    func registerCancel(token: String) async {
        await backend.notify("register", "cancel", ["token": .string(token)])
    }
}

// MARK: - Server capabilities

extension TackyAPI {
    func capsServerFeatures(_ acc: String) async throws -> [String] {
        try await backend.request("caps", "serverFeatures", ["acc": .string(acc)]).stringArray
    }

    func capsServerIdentities(_ acc: String) async throws -> [ServerIdentity] {
        try await backend.request("caps", "serverIdentities", ["acc": .string(acc)]).arrayValue.map(ServerIdentity.init)
    }

    /// `jabber:iq:version` of a JID.
    func capsSoftwareVersion(_ acc: String, to: String) async throws -> SoftwareVersion {
        SoftwareVersion(try await backend.request("caps", "softwareVersion", ["acc": .string(acc), "to": .string(to)]))
    }
}

// MARK: - Push (XEP-0357)

extension TackyAPI {
    /// `unknown`, `unsupported`, `supported`.
    func pushSupported(_ acc: String) async throws -> String {
        try await backend.request("push", "supported", ["acc": .string(acc)]).stringValue
    }

    /// Declare a target this device wants registered; re-sent with every
    /// sibling on each fresh session, so APNs and PushKit tokens correlate.
    func pushSetTarget(_ acc: String, serviceJID: String, node: String, options: [String: String]) async {
        await backend.notify("push", "setTarget", [
            "acc": .string(acc), "serviceJid": .string(serviceJID), "node": .string(node), "options": JSONValue(options)
        ])
    }

    func pushRemoveTarget(_ acc: String, serviceJID: String, node: String) async {
        await backend.notify("push", "removeTarget", ["acc": .string(acc), "serviceJid": .string(serviceJID), "node": .string(node)])
    }
}

// MARK: - Calls

extension TackyAPI {
    /// Ring a contact; the reply is the call's sid, and `calls Outgoing` precedes it.
    func callsStart(_ acc: String, to: String, video: Bool) async throws -> String {
        try await backend.request("calls", "start", ["acc": .string(acc), "to": .string(to), "video": .number(video ? 1 : 0)]).stringValue
    }

    func callsAccept(_ acc: String, sid: String) async {
        await backend.notify("calls", "accept", ["acc": .string(acc), "sid": .string(sid)])
    }

    func callsReject(_ acc: String, sid: String, reason: String = "decline") async {
        await backend.notify("calls", "reject", ["acc": .string(acc), "sid": .string(sid), "reason": .string(reason)])
    }

    func callsHangup(_ acc: String, sid: String, reason: String = "success") async {
        await backend.notify("calls", "hangup", ["acc": .string(acc), "sid": .string(sid), "reason": .string(reason)])
    }

    func callsSetVideo(_ acc: String, sid: String, on: Bool) async {
        await backend.notify("calls", "setVideo", ["acc": .string(acc), "sid": .string(sid), "on": .number(on ? 1 : 0)])
    }

    /// Every call in flight for an account.
    func callsList(_ acc: String) async throws -> [CallRow] {
        try await backend.request("calls", "list", ["acc": .string(acc)]).arrayValue.map(CallRow.init)
    }

    /// The `host` media backend's answers (media_host.tcl): `localDescription`
    /// `{sdp, sdpType}`, `iceCandidate {candidate, mid?}`, `gatheringState
    /// {state}`, `connectionState {state}`, `track {track, kind, mid}`,
    /// `error {op, reason}`; every one carries `pc` and `type`.
    func mediaHostEvent(pc: String, type: String, fields: TackyArgs) async {
        var args = fields
        args["pc"] = .string(pc)
        args["type"] = .string(type)
        await backend.notify("media", "hostEvent", args)
    }

    func mediaBackend() async throws -> String {
        try await backend.request("media", "backend").stringValue
    }
}

// MARK: - People and gateways

extension TackyAPI {
    func searchServices(_ acc: String) async throws -> [TackyService] {
        try await backend.request("search", "services", ["acc": .string(acc)]).arrayValue.map(TackyService.init)
    }

    func searchForm(_ acc: String, service: String) async throws -> DataForm {
        DataForm(try await backend.request("search", "form", ["acc": .string(acc), "service": .string(service)]))
    }

    /// `{rows: [{jid, fields}]}`.
    func searchSubmit(_ acc: String, service: String, form: DataForm, values: [String: JSONValue]) async throws -> [(jid: String, fields: [String: String])] {
        try await backend.request("search", "submit", [
            "acc": .string(acc), "service": .string(service), "form": form.raw, "values": .object(values)
        ])["rows"].arrayValue.map { ($0["jid"].stringValue, $0["fields"].objectValue.mapValues(\.stringValue)) }
    }

    func adhocList(_ acc: String, jid: String) async throws -> [(node: String, name: String, jid: String)] {
        try await backend.request("adhoc", "list", ["acc": .string(acc), "jid": .string(jid)]).arrayValue.map {
            ($0["node"].stringValue, $0["name"].stringValue, $0["jid"].stringValue)
        }
    }

    func adhocExecute(_ acc: String, jid: String, node: String, sessionID: String? = nil, action: String? = nil, form: JSONValue? = nil, values: [String: JSONValue]? = nil) async throws -> JSONValue {
        try await backend.request("adhoc", "execute", TackyArgs.compact([
            ("acc", .string(acc)), ("jid", .string(jid)), ("node", .string(node)),
            ("sessionid", sessionID.map(JSONValue.string)), ("action", action.map(JSONValue.string)),
            ("form", form), ("values", values.map(JSONValue.object))
        ]))
    }
}

// MARK: - WebXDC (XEP-0491)

extension TackyAPI {
    func webxdcSelf(_ acc: String, chat: String) async throws -> WebxdcSelf {
        WebxdcSelf(try await backend.request("webxdc", "self", ["acc": .string(acc), "chat": .string(chat)]))
    }

    func webxdcUpdates(_ acc: String, chat: String, instance: String, since: Int, limit: Int? = nil) async throws -> [WebxdcUpdate] {
        try await backend.request("webxdc", "updates", TackyArgs.compact([
            ("acc", .string(acc)), ("chat", .string(chat)), ("instance", .string(instance)),
            ("since", .number(Double(since))), ("limit", limit.map { .number(Double($0)) })
        ])).arrayValue.map(WebxdcUpdate.init)
    }

    /// Store and send an update; the app hears its own update through the listener.
    func webxdcSend(_ acc: String, chat: String, instance: String, payload: String?, info: String?, document: String?, summary: String?) async {
        await backend.notify("webxdc", "send", TackyArgs.compact([
            ("acc", .string(acc)), ("chat", .string(chat)), ("instance", .string(instance)),
            ("payload", payload.map(JSONValue.string)), ("info", info.map(JSONValue.string)),
            ("document", document.map(JSONValue.string)), ("summary", summary.map(JSONValue.string))
        ]))
    }

    /// The manifest, the icon and the file list of an `.xdc` on disk.
    func webxdcInfo(_ acc: String, path: String) async throws -> WebxdcInfo {
        WebxdcInfo(try await backend.request("webxdc", "info", ["acc": .string(acc), "path": .string(path)]))
    }

    /// The same, with the files copied out under `dir` for a host that serves a directory.
    func webxdcExtract(_ acc: String, path: String, dir: String) async throws -> WebxdcInfo {
        WebxdcInfo(try await backend.request("webxdc", "extract", ["acc": .string(acc), "path": .string(path), "dir": .string(dir)]))
    }
}

// MARK: - Settings and log

extension TackyAPI {
    func settingGet(_ key: String, acc: String? = nil) async throws -> String {
        try await backend.request("setting", "get", TackyArgs.compact([("key", .string(key)), ("acc", acc.map(JSONValue.string))])).stringValue
    }

    func settingSet(_ key: String, value: String, acc: String? = nil) async {
        await backend.notify("setting", "set", TackyArgs.compact([("key", .string(key)), ("value", .string(value)), ("acc", acc.map(JSONValue.string))]))
    }

    /// `verbose`, `debug`, `info`, `warning`, `error`, `fatal`, `none`.
    func logSetLevel(_ level: String) async {
        await backend.notify("log", "setlevel", ["level": .string(level)])
    }

    func logSetEnabled(_ enabled: Bool) async {
        await backend.notify("log", "setenabled", ["enabled": .bool(enabled)])
    }

    func logGetFile() async throws -> String {
        try await backend.request("log", "getfile").stringValue
    }

    func logWrite(level: String, text: String) async {
        await backend.notify("log", "write", ["level": .string(level), "text": .string(text), "obj": .string("ios")])
    }
}
