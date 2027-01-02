import Foundation

/// The events the screens switch on, read off the backend's frames.
///
/// Every backend event reaches the app: the ones a screen needs are typed
/// here, and `.raw` carries the frame for the rest (`XMPPEvent.raw` is
/// always there, whatever the kind, for a model that reads a field this
/// enum does not name). Event names are bare, brackets stripped. The names
/// and fields are the porting guide's (`anotherim-web/docs/porting-from-qt.md`).
enum XMPPEventKind: Equatable, Sendable {
    // -- the backend and the store --
    case backendDead(String)
    /// `error <MethodError>` or any `error` event: `{module, method, message}`.
    case backendError(String)
    /// `tier`: `call` (accounts.db only, a background wake's K1), `main`
    /// (everything open), empty from a backend before 1.0.4 (= `main`).
    case storageUnlocked(tier: String)
    case storageLocked(reason: String)
    case storageDestroyed
    /// `storage FoundPlaintext {keyrings}`: accounts.db opened plaintext beside its keyrings, moved aside
    case storageFoundPlaintext(keyrings: [String])
    /// `storage Upgrading {acc, done, total, step}`: an account's store doing its one-time work before it starts
    case storageUpgrading(done: Int, total: Int, step: String)
    /// `storage Upgraded {acc, step}`: that work is over
    case storageUpgraded
    /// `synced`: another device of the account made the change
    case settingChanged(key: String, value: String, synced: Bool)

    // -- accounts and connection --
    case accountAdded
    case accountRemoved
    case accountEnabled
    case accountDisabled
    /// `conn State`, already folded into the app's state enum.
    case connectionState(XMPPConnectionState)
    /// `conn AuthError {message, code, relink, replaced}`: sign-in refused.
    case authError(AuthFailure)
    /// `conn ConnError {message}`: a failure being retried.
    case connError(String)
    /// `conn Disconnected {message}`: a final one.
    case disconnected(String)
    /// `conn Features {features}`: the server's post-auth namespaces, on every ready.
    case features([String])
    /// `account CertificateUntrusted {...}` (an account's or a sign-up's) or
    /// `setting CertificateUntrusted {...}` (the app's own request): the
    /// server's certificate was refused and the connect failed; the user is
    /// asked (CERTPIN).
    case certificateUntrusted(UntrustedCertificate)

    // -- the chat list --
    case chatListItem(ChatEntry)
    case chatListRemove(jid: String)
    /// `chatlist Changed`: re-read the list.
    case chatListChanged
    /// `chats Updated {jid}`: a genuinely new message arrived in the chat.
    case chatUpdated(jid: String)
    /// `chatlist Moved {from, to}` (libtacky 1.3.9): a chat is another chat
    /// JID from now on (a room's private chat following its occupant's
    /// nick), told before its rows' `Remove` and `Item`.
    case chatListMoved(from: String, to: String)
    /// Another device's draft for a chat (the sync store's `draft/<chat>`,
    /// libtacky 1.3; 1.2's `chats Draft`); `text` empty when the draft went.
    /// Told by XMPPRuntime from `sync Changed`.
    case draft(jid: String, text: String, stamp: String)
    /// A chat's draft in the sync store changed, here or on another device:
    /// the chat list's row shows it (1.2's row carried `draft`).
    case draftStored(jid: String, text: String, stamp: String)
    /// The chat's own pins changed, here or on another of our devices (the
    /// sync store's `pins/<chat>`; 1.2's `chats PinnedMessages`). `pins` is
    /// nil: the reader reads the list again (`TackyAPI.chatPinnedMessages`).
    case pinnedMessages(TackyTypes.ChatsPinnedMessagesEvent)
    /// The people hidden in a room changed, here or on another of our devices (the sync store's
    /// `hide/<room>/…`, anotherim-js state/hidden-senders.ts): the room reads its list again.
    case hiddenSenders(room: String)
    /// Who waits for an answer to their contact request now, told by XMPPRuntime as one comes, is answered or goes.
    case openRequests(Set<BareJID>)
    /// `sync Changed {ns, key, …}`: an entry of the account's sync store
    /// changed (XMPPRuntime keeps the copy and tells the kinds above).
    case syncChanged(key: String, remote: Bool)
    /// `sync Synced`: the account's store is in step with the server.
    /// `chats SharedPins`: the chat's pins for both or for everyone, every one of them, after a change.
    case chatSharedPins(TackyTypes.ChatsSharedPinsEvent)
    case syncSynced
    /// `notify Settings {jid, muted, mentions, until}` (NOTIFY.md §2).
    case notifySettings(jid: String, muted: Bool, mentions: Bool, until: String)
    /// `notify Notify`: a message worth an alert, never for a chat being looked at (LocalNotices).
    case notify(TackyTypes.NotifyNotifyEvent)
    /// `notify MissedCall`: a call nobody here answered.
    case notifyMissedCall(TackyTypes.NotifyMissedCallEvent)
    /// `notify Sealed`: a message kept sealed while the messages are closed: who wrote, never what.
    case notifySealed(TackyTypes.NotifySealedEvent)
    /// `notify SealedRead`: a chat read on another device while the messages are closed.
    case notifySealedRead(chat: String)
    /// A push registration that did not go through, told for every failed attempt.
    case pushRefused(TackyTypes.PushRefusedEvent)
    /// One refused before went through.
    case pushAccepted(TackyTypes.PushAcceptedEvent)

    // -- messages (all keyed by `jid` = the chat) --
    case messageNew(jid: String, message: TackyMessage)
    case messageEdited(jid: String, message: TackyMessage)
    /// A key that is present wins even when empty: `nil` means "not in the event".
    case messageStatus(jid: String, timestamp: Int64, serverStatus: String?, remoteStatus: String?, failReason: String?, encryption: String?, error: String?)
    case messageReactions(jid: String, timestamp: Int64, reactions: [String: TackyReaction])
    /// Re-key the row when `newTimestamp` differs.
    case messageConfirmed(jid: String, timestamp: Int64, newTimestamp: Int64, serverStatus: String)
    /// `moderatedBy` and `reason` are set for a room moderator's retraction (XEP-0425), `""` otherwise.
    case messageRetracted(jid: String, timestamp: Int64, moderatedBy: String, reason: String)
    /// The chat's read point moved (from this or another device).
    case messageOwnRead(jid: String, timestamp: Int64)
    /// `message Readers`: one reader of a room, or a 1:1 chat's peer, read further (ChatReaders.swift).
    case messageReaders(TackyTypes.MessageReadersEvent)
    /// `webxdc Update`, `webxdc Realtime`: an app in a chat got an update, or data worth nothing late
    case webxdcUpdate(TackyTypes.WebxdcUpdateEvent)
    case webxdcRealtime(TackyTypes.WebxdcRealtimeEvent)
    /// The chat's newest timestamp; rejoin the live tail when reached.
    case messageTail(jid: String, timestamp: Int64)
    /// A row leaves the chat with no tombstone: a day's unreadable run moved
    /// to a newer stamp (its `New` follows), or a placeholder folded into it.
    case messageRemoved(jid: String, timestamp: Int64)
    /// `message Deleted {jid, ids}`: rows deleted from this device (here or by
    /// another window of the app), by their row ids.
    case messageDeleted(jid: String, ids: [String])
    /// An empty `jid` is the account-wide bracket.
    case messageCatchupStarted(jid: String)
    case messageCatchupDone(jid: String, count: Int)
    /// `nick` names the room occupant; `""` in a 1:1 or a private message.
    case messageChatState(jid: String, state: String, nick: String)
    case messageCleared(jid: String)
    /// Our edit, retraction or reaction refused after it went; the row is back as it was already.
    case messageEditRefused(jid: String, change: String, reason: String)
    /// `message ActionRefused`: the sender of a message refused a press of ours on its button (XEP-0439).
    case messageActionRefused(TackyTypes.MessageActionRefusedEvent)
    /// A stranger's message the stranger rule dropped.
    case messageBlocked(from: String, reason: String)
    /// `file Update` for a transfer the backend carries (unused by this app, which does its own HTTP).
    case fileUpdate(JSONValue)
    /// A chat's disappearing-messages timer, set here, on another of our devices, by the peer or a room's moderator.
    case ephemeralTimerChanged(jid: String, seconds: Int)

    // -- people --
    /// `roster Changed {action: add|update|remove|clear, jid?}`.
    case rosterChanged(action: String, jid: String)
    /// `roster Subscribe {jid, type, nick, status, preauth}`.
    case rosterSubscribe(jid: String, type: String, nick: String, status: String, preauth: Bool)
    /// `presence Changed {jid}` (or `{action: clear}`).
    case presenceChanged(jid: String)
    /// `presence Own`: our own show or status moved, on this device or by our mood.
    case presenceOwn(TackyTypes.PresenceOwnEvent)
    /// `status Changed`: a JID's one status (their mood, else a device's status) moved, ours included.
    case statusChanged(TackyTypes.StatusChangedEvent)
    case nickChanged(jid: String)
    case vcardUpdate
    /// `vcard Changed {jid}`: a contact's profile we hold changed; `vcard fetch` reads it again.
    case vcardChanged(jid: String)
    /// `avatar Update {jid, hash}`; `hash == ""` means removed.
    case avatarUpdate(jid: String, hash: String)
    case avatarProgress(message: String)
    case blockingChanged([String])
    case capsServerFeatures(features: [String], identities: [ServerIdentity])
    case searchServices([TackyService])

    // -- OMEMO --
    case omemoTrustList(jid: String, rows: [OmemoTrustRow])
    case omemoEnabled(jid: String, enabled: Bool)
    /// `omemo ChatState`: a chat's encryption or why it is so changed, or a list its messages wait for could not be read
    case omemoChatState(jid: String)
    case omemoBlindTrust(Bool)
    case omemoTrustChanged(jid: String, device: Int)
    /// `fingerprint`: the key the device claims now, lowercase hex. Sent
    /// both for a change that waits for the user (the trust list's
    /// `new_fingerprint`) and for one blind trust took by itself.
    case omemoFingerprintChanged(jid: String, device: Int, fingerprint: String)
    /// `omemo NewDevice`: a device whose key came in and that nothing will
    /// encrypt to until the user decides (blind trust off, or a device of
    /// that JID verified); `own` for one of our own account's.
    case omemoNewDevice(TackyTypes.OmemoNewDeviceEvent)
    /// A comparison with another device of the account began or moved on (libtacky `verify`); one this device
    /// did not start (`role` responder) is the cue to open its window.
    case verifySession(TackyTypes.VerifySession)
    /// Devices of the account nobody decided about, seen online now.
    case verifyUndecided([TackyTypes.OmemoTrust])
    /// The history's asking moved on: `Progress` (chats `done` of `total`), `Pulled`, `Received`, `DeviceOutdated`.
    case historyChanged(name: String, done: Int, total: Int)
    /// A message OMEMO could not open. The event's `reason` is a code word
    /// (not_for_us, crypto, payload, malformed, untrusted, downgrade, sce,
    /// unknown_sender) and its `text` the placeholder; nothing here reads
    /// either, since the backend writes that text as the body of the row the
    /// `message New` after it carries, and the bubble shows it as any body.
    case omemoDecryptFailed(jid: String, device: Int)
    /// `omemo IdentityReady {device, fingerprint}`: the account's OMEMO
    /// identity was just made (a new account's first connect, a backup
    /// import, a wipe that renewed this device), after the connection was
    /// ready; until then `device_id` answers 0 and `own_fingerprint` "".
    case omemoIdentityReady(device: Int, fingerprint: String)

    // -- OTR secret chats (`jid`: the peer's full JID) --
    /// `otr Request`: a contact's device asks for a secret chat, a pending row in the list
    case otrRequest(jid: String, name: String)
    case otrState(jid: String, state: TackyTypes.OtrStateReply)
    case otrSmp(jid: String, phase: TackyTypes.OtrSmpPhase, question: String)
    /// `text`: libtacky's words or the peer's own (`SecretSession.Failure`)
    case otrError(jid: String, text: String)

    // -- registration (keyed by the client's token) --
    /// `challenges`: the XEP-0158 challenges the server's form offers
    /// (`pow`, `captcha`, both or none); `challenge`: the one answered.
    case registerForm(token: String, challenges: [String], challenge: String)
    case registerMediaReady(token: String, variable: String)
    case registerSuccess(token: String)
    case registerError(token: String, message: String)

    // -- calls and media --
    /// Every `calls` event, with its name and fields: `Outgoing {sid, to}`,
    /// `Incoming {sid, from, video}`, `Ringing`, `Active`, `Ended`,
    /// `Failed {reason}`, `Warning {reason}`, `Security {sas_emoji…}`, ...
    case call(name: String, sid: String, args: JSONValue)
    /// `media HostCommand {op, pc, …}`: a verb for the app's peer connection (media_host.tcl).
    case mediaHostCommand(op: String, pc: String, args: JSONValue)

    // -- group chats (GROUPCHATS-SPEC.md) --
    /// Every `muc`, `bookmarks`, `mucsub` event and the room-scoped `omemo` ones.
    case room(RoomEvent)
    /// Every `groupcall` event.
    case groupCall(GroupCallEvent)
    /// Every `mux` event and `muxvoice <Moved>` (libtacky 1.3, rooms with channels).
    case muc2(Muc2Event)
    /// `author Changed {chat, from, name}`, or `{chat, authors}` for several at
    /// once (since 1.1.0: an archive page, a catch-up): author JID to name.
    case authorChanged(chat: String, names: [String: String])
    /// `captcha Challenge`: a room (or a server) wants a CAPTCHA answered.
    case captchaChallenge(TackyTypes.CaptchaChallengeEvent)

    /// The chat list's folders (the sync store's `workspaces`, libtacky 1.3;
    /// 1.2's `tags Changed`) or the active one: told by XMPPRuntime (install-wide).
    case tagsChanged(TackyTypes.TagsChangedEvent)

    /// Anything not named above; `XMPPEvent.raw` has the frame.
    case other
}

struct XMPPEvent: Equatable, Sendable {
    /// The account the event is for; `nil` for the install-wide ones.
    let account: BareJID?
    let kind: XMPPEventKind
    let raw: TackyEvent

    init(account: BareJID?, kind: XMPPEventKind, raw: TackyEvent) {
        self.account = account
        self.kind = kind
        self.raw = raw
    }

    /// The frame folded into the app's vocabulary.
    init(_ raw: TackyEvent) {
        account = raw.acc.flatMap { try? BareJID($0) }
        kind = XMPPEvent.kind(of: raw)
        self.raw = raw
    }

    /// A Tcl list as the backend sends one: an array, or one string of words.
    private static func words(_ value: JSONValue) -> [String] {
        value.arrayValue.isEmpty
            ? value.stringValue.split(whereSeparator: \.isWhitespace).map(String.init)
            : value.stringArray
    }

    // swiftlint:disable:next cyclomatic_complexity
    private static func kind(of event: TackyEvent) -> XMPPEventKind {
        let args = event.args
        let jid = event.jid
        switch (event.module, event.name) {
        case ("backend", "Dead"):
            return .backendDead(args["error"].stringValue)

        case ("error", _):
            let text = args["message"].stringValue
            let module = args["module"].stringValue
            let method = args["method"].stringValue
            return .backendError(module.isEmpty ? text : "\(module) \(method): \(text)")

        case ("storage", "Unlocked"):
            return .storageUnlocked(tier: args["tier"].stringValue)

        case ("storage", "Locked"):
            return .storageLocked(reason: args["reason"].stringValue)

        case ("storage", "Destroyed"):
            return .storageDestroyed

        case ("storage", "FoundPlaintext"):
            return .storageFoundPlaintext(keyrings: args["keyrings"].stringArray)

        case ("storage", "Upgrading"):
            return .storageUpgrading(done: args["done"].intValue, total: args["total"].intValue, step: args["step"].stringValue)

        case ("storage", "Upgraded"):
            return .storageUpgraded

        case ("setting", "Changed"):
            return .settingChanged(key: args["key"].stringValue, value: args["value"].stringValue, synced: args["synced"].boolValue)

        case ("account", "Added"): return .accountAdded
        case ("account", "Removed"): return .accountRemoved
        case ("account", "Enabled"): return .accountEnabled
        case ("account", "Disabled"): return .accountDisabled

        case ("conn", "State"):
            return .connectionState(XMPPConnectionState(
                wire: TackyConnState(wire: args["state"].stringValue),
                retryIn: args["retry_in"].intValue,
                attempt: args["attempt"].intValue
            ))

        case ("conn", "AuthError"): return .authError(AuthFailure(args))
        case ("conn", "ConnError"): return .connError(args["message"].stringValue)
        case ("conn", "Disconnected"): return .disconnected(args["message"].stringValue)
        case ("conn", "Features"): return .features(args["features"].stringArray)
        case ("account", "CertificateUntrusted"): return .certificateUntrusted(UntrustedCertificate(args))
        case ("setting", "CertificateUntrusted"): return .certificateUntrusted(UntrustedCertificate(args, scope: .app))

        case ("chatlist", "Item"): return .chatListItem(ChatEntry(args["item"]))
        case ("chatlist", "Remove"): return .chatListRemove(jid: jid)
        case ("chatlist", "Changed"): return .chatListChanged
        case ("chats", "Updated"): return .chatUpdated(jid: jid)
        case ("chats", "SharedPins"): return event.decode(TackyTypes.ChatsSharedPinsEvent.self).map(XMPPEventKind.chatSharedPins) ?? .other

        case ("chatlist", "Moved"): return .chatListMoved(from: args["from"].stringValue, to: args["to"].stringValue)

        case ("sync", "Changed"):
            // Read by XMPPRuntime, which keeps the store's copy and tells the
            // drafts, pins and folders kept there as their own kinds.
            return .syncChanged(key: args["key"].stringValue, remote: args["remote"].boolValue)

        case ("sync", "Synced"): return .syncSynced

        case ("notify", "Settings"):
            return .notifySettings(jid: jid, muted: args["muted"].boolValue, mentions: args["mentions"].boolValue, until: args["until"].stringValue)

        case ("notify", "Notify"): return event.decode(TackyTypes.NotifyNotifyEvent.self).map(XMPPEventKind.notify) ?? .other
        case ("notify", "MissedCall"): return event.decode(TackyTypes.NotifyMissedCallEvent.self).map(XMPPEventKind.notifyMissedCall) ?? .other
        case ("notify", "Sealed"): return event.decode(TackyTypes.NotifySealedEvent.self).map(XMPPEventKind.notifySealed) ?? .other
        case ("notify", "SealedRead"): return .notifySealedRead(chat: args["chat"].stringValue)
        case ("push", "Refused"): return event.decode(TackyTypes.PushRefusedEvent.self).map(XMPPEventKind.pushRefused) ?? .other
        case ("push", "Accepted"): return event.decode(TackyTypes.PushAcceptedEvent.self).map(XMPPEventKind.pushAccepted) ?? .other

        case ("message", "New"): return .messageNew(jid: jid, message: TackyMessage(args["message"]))
        case ("message", "Edited"): return .messageEdited(jid: jid, message: TackyMessage(args["message"]))

        case ("message", "Status"):
            let fields = args.objectValue
            return .messageStatus(
                jid: jid, timestamp: args["timestamp"].int64Value,
                serverStatus: fields["server_status"]?.stringValue,
                remoteStatus: fields["remote_status"]?.stringValue,
                failReason: fields["fail_reason"]?.stringValue,
                encryption: fields["encryption"]?.stringValue,
                error: fields["error"]?.stringValue
            )

        case ("message", "Reactions"):
            return .messageReactions(jid: jid, timestamp: args["timestamp"].int64Value, reactions: TackyReaction.parse(args["reactions"]))

        case ("message", "Confirmed"):
            return .messageConfirmed(
                jid: jid, timestamp: args["timestamp"].int64Value,
                newTimestamp: args["newtimestamp"].int64Value, serverStatus: args["server_status"].stringValue
            )

        case ("message", "Retracted"):
            return .messageRetracted(
                jid: jid, timestamp: args["timestamp"].int64Value,
                moderatedBy: args["moderated_by"].stringValue, reason: args["reason"].stringValue
            )

        case ("message", "OwnRead"): return .messageOwnRead(jid: jid, timestamp: args["timestamp"].int64Value)
        case ("message", "Readers"): return event.decode(TackyTypes.MessageReadersEvent.self).map(XMPPEventKind.messageReaders) ?? .other
        case ("webxdc", "Update"): return event.decode(TackyTypes.WebxdcUpdateEvent.self).map(XMPPEventKind.webxdcUpdate) ?? .other
        case ("webxdc", "Realtime"): return event.decode(TackyTypes.WebxdcRealtimeEvent.self).map(XMPPEventKind.webxdcRealtime) ?? .other
        case ("message", "Tail"): return .messageTail(jid: jid, timestamp: args["timestamp"].int64Value)

        // A disappearing message's end, the app keeping no history of it
        // (`preserve_history` 0): libtacky deletes the row, edits and all,
        // and says so as `Expired`, to be handled as `Removed` (upstream #27).
        case ("message", "Removed"), ("message", "Expired"):
            return .messageRemoved(jid: jid, timestamp: args["timestamp"].int64Value)

        case ("message", "Deleted"): return .messageDeleted(jid: jid, ids: args["ids"].stringArray)
        case ("message", "CatchupStarted"): return .messageCatchupStarted(jid: jid)
        case ("message", "CatchupDone"): return .messageCatchupDone(jid: jid, count: args["count"].intValue)

        case ("message", "ChatState"):
            return .messageChatState(jid: jid, state: args["state"].stringValue, nick: args["nick"].stringValue)

        case ("message", "Cleared"): return .messageCleared(jid: jid)

        case ("message", "EditRefused"):
            let why = args["condition"].stringValue == "too-large" ? TackyMessage.tooLongWords : args["error"].stringValue
            return .messageEditRefused(jid: jid, change: args["change"].stringValue, reason: why.isEmpty ? args["condition"].stringValue : why)

        case ("message", "ActionRefused"): return event.decode(TackyTypes.MessageActionRefusedEvent.self).map(XMPPEventKind.messageActionRefused) ?? .other
        case ("message", "Blocked"): return .messageBlocked(from: args["from"].stringValue, reason: args["reason"].stringValue)
        case ("file", "Update"): return .fileUpdate(args)
        case ("ephemeral", "TimerChanged"): return .ephemeralTimerChanged(jid: jid, seconds: max(0, args["seconds"].intValue))

        case ("roster", "Changed"): return .rosterChanged(action: args["action"].stringValue, jid: jid)

        case ("roster", "Subscribe"):
            return .rosterSubscribe(
                jid: jid, type: args["type"].stringValue, nick: args["nick"].stringValue,
                status: args["status"].stringValue, preauth: args["preauth"].boolValue
            )

        default:
            return kind(ofContactEvent: event)
        }
    }

    /// The second half of `kind(of:)`: presence, profiles, OMEMO, registration,
    /// calls and rooms. A switch this long is kept under SwiftLint's size limits
    /// by the split alone; the two halves share no state.
    private static func kind(ofContactEvent event: TackyEvent) -> XMPPEventKind {
        let args = event.args
        let jid = event.jid
        switch (event.module, event.name) {
        case ("presence", "Changed"): return .presenceChanged(jid: jid)
        case ("presence", "Own"): return event.decode(TackyTypes.PresenceOwnEvent.self).map(XMPPEventKind.presenceOwn) ?? .other
        case ("status", "Changed"): return event.decode(TackyTypes.StatusChangedEvent.self).map(XMPPEventKind.statusChanged) ?? .other
        case ("nick", "Changed"): return .nickChanged(jid: jid)
        case ("vcard", "Update"): return .vcardUpdate
        case ("vcard", "Changed"): return .vcardChanged(jid: jid)
        case ("avatar", "Update"): return .avatarUpdate(jid: jid, hash: args["hash"].stringValue)
        case ("avatar", "Progress"): return .avatarProgress(message: args["message"].stringValue)
        case ("blocking", "Changed"): return .blockingChanged(args["list"].stringArray)

        case ("caps", "ServerFeatures"):
            return .capsServerFeatures(features: args["features"].stringArray, identities: args["identities"].arrayValue.map(ServerIdentity.init))

        case ("search", "Services"): return .searchServices(args["services"].arrayValue.map(TackyService.init))

        case ("omemo", "TrustList"): return .omemoTrustList(jid: jid, rows: args["trustList"].arrayValue.map(OmemoTrustRow.init))
        case ("omemo", "Enabled"): return .omemoEnabled(jid: jid, enabled: args["value"].boolValue)
        case ("omemo", "ChatState"): return .omemoChatState(jid: jid)
        case ("omemo", "BlindTrust"): return .omemoBlindTrust(args["value"].boolValue)
        case ("omemo", "TrustChanged"): return .omemoTrustChanged(jid: jid, device: args["device"].intValue)

        case ("omemo", "FingerprintChanged"):
            return .omemoFingerprintChanged(jid: jid, device: args["device"].intValue, fingerprint: args["fingerprint"].stringValue)

        case ("omemo", "NewDevice"):
            return event.decode(TackyTypes.OmemoNewDeviceEvent.self).map(XMPPEventKind.omemoNewDevice) ?? .other

        case ("verify", "Session"): return .verifySession(TackyTypes.VerifySession(fromWire: args))
        case ("verify", "Undecided"): return .verifyUndecided(args["devices"].arrayValue.map(TackyTypes.OmemoTrust.init(fromWire:)))

        case ("history", "Progress"), ("history", "Pulled"), ("history", "Received"), ("history", "DeviceOutdated"):
            return .historyChanged(name: event.name.trimmingCharacters(in: CharacterSet(charactersIn: "<>")),
                                   done: args["done"].intValue, total: args["total"].intValue)

        case ("omemo", "DecryptFailed"): return .omemoDecryptFailed(jid: jid, device: args["device"].intValue)

        case ("omemo", "IdentityReady"):
            return .omemoIdentityReady(device: args["device"].intValue, fingerprint: args["fingerprint"].stringValue)

        case ("otr", "Request"): return .otrRequest(jid: jid, name: args["name"].stringValue)
        case ("otr", "State"): return .otrState(jid: jid, state: TackyTypes.OtrStateReply(fromWire: args))
        case ("otr", "Smp"): return .otrSmp(jid: jid, phase: TackyTypes.OtrSmpPhase(fromWire: args["phase"]), question: args["question"].stringValue)
        case ("otr", "Error"): return .otrError(jid: jid, text: args["text"].stringValue)

        case ("register", "Form"): return .registerForm(token: args["token"].stringValue, challenges: Self.words(args["challenges"]), challenge: args["challenge"].stringValue)

        case ("register", "MediaReady"): return .registerMediaReady(token: args["token"].stringValue, variable: args["var"].stringValue)
        case ("register", "Success"): return .registerSuccess(token: args["token"].stringValue)
        case ("register", "Error"): return .registerError(token: args["token"].stringValue, message: args["message"].stringValue)

        case ("calls", let name): return .call(name: name, sid: args["sid"].stringValue, args: args)
        case ("media", "HostCommand"): return .mediaHostCommand(op: args["op"].stringValue, pc: args["pc"].stringValue, args: args)

        case ("muc", _), ("bookmarks", _), ("mucsub", _), ("omemo", "RoomStatus"), ("omemo", "MembersUnreachable"):
            return RoomEvent.from(event).map(XMPPEventKind.room) ?? .other

        case ("groupcall", _):
            return GroupCallEvent.from(event).map(XMPPEventKind.groupCall) ?? .other

        case ("mux", _), ("muxvoice", _):
            return Muc2Event.from(event).map(XMPPEventKind.muc2) ?? .other

        case ("author", "Changed"):
            var names = args["authors"].objectValue.mapValues(\.stringValue)
            if !args["from"].stringValue.isEmpty { names[args["from"].stringValue] = args["name"].stringValue }
            return .authorChanged(chat: jid.isEmpty ? args["chat"].stringValue : jid, names: names)

        case ("captcha", "Challenge"):
            return event.decode(TackyTypes.CaptchaChallengeEvent.self).map(XMPPEventKind.captchaChallenge) ?? .other

        default:
            return .other
        }
    }
}
