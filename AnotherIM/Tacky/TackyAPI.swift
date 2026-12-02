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

    /// Set a chat's mute outright (`notify set`); synced to our other devices.
    /// `quiet`: every message with no sound unless it mentions us (libtacky 1.3).
    func notifySet(_ acc: String, chat: String, muted: Bool, quiet: Bool? = nil) async {
        await backend.tell(TackyWire.Notify.set(acc: acc, chat: chat, muted: muted ? "1" : "0", quiet: quiet))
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

/// What `blocking report` answered: the report went with the block, or the
/// server does not read reports and the JID was blocked alone.
enum ReportOutcome: Equatable, Sendable {
    case reported
    case blockedOnly

    init(answer: String) {
        self = answer == "blocked" ? .blockedOnly : .reported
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
}
