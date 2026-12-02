import Foundation

// The group chat surface of the backend (GROUPCHATS-SPEC.md §6): the `muc`,
// `bookmarks`, `mucsub`, `groupcall`, `captcha`, `disco` and room-scoped
// `omemo` methods the screens call, in TackyAPI's style. A room is named by
// its bare JID everywhere here; its history (the `message` module) is the
// chat `room@service?join` (`RoomAddress.chat`).

/// `muc discover_rooms`: one room a service lists.
struct DiscoveredRoom: Equatable, Sendable, Identifiable {
    let jid: String
    let name: String
    /// How many are in it, when the service says; `nil` when not.
    let occupants: Int?

    var id: String { jid }

    init(_ value: [String: JSONValue]) {
        jid = (value["jid"] ?? .null).stringValue.lowercased()
        name = (value["name"] ?? .null).stringValue
        occupants = (value["occupants"] ?? .null).int
    }
}

/// `muc get_list`: one row of a room's affiliation or role list.
struct RoomListItem: Equatable, Sendable, Identifiable {
    let jid: String
    let nick: String
    let role: String
    let affiliation: String
    let reason: String

    var id: String { jid.isEmpty ? nick : jid }

    init(_ value: [String: JSONValue]) {
        jid = (value["jid"] ?? .null).stringValue.lowercased()
        nick = (value["nick"] ?? .null).stringValue
        role = (value["role"] ?? .null).stringValue
        affiliation = (value["affiliation"] ?? .null).stringValue
        reason = (value["reason"] ?? .null).stringValue
    }

    init(jid: String, nick: String = "", role: String = "", affiliation: String, reason: String = "") {
        self.jid = jid.lowercased()
        self.nick = nick
        self.role = role
        self.affiliation = affiliation
        self.reason = reason
    }
}

// MARK: - muc

extension TackyAPI {
    /// Enter a room; answers once the room took us in, with the nick it gave us.
    func mucJoin(_ acc: String, jid: String, nick: String, password: String? = nil, history: TackyTypes.MucHistory? = nil) async throws -> TackyTypes.MucJoined {
        try await backend.call(TackyWire.Muc.join(acc: acc, jid: jid, history: history, nick: nick, password: password.flatMap { $0.isEmpty ? nil : $0 }))
    }

    /// Join the room a link names, its `password` presented as the join's:
    /// a XEP-0488 invite token or the room's own password. Answers once the
    /// room has taken us in; its refusal is thrown in its words.
    @discardableResult
    func mucJoinByLink(_ acc: String, uri: String, nick: String) async throws -> String {
        try await backend.request(TackyWire.Muc.joinByLink(acc: acc, uri: uri, nick: nick.isEmpty ? nil : nick)).stringValue
    }

    func mucLeave(_ acc: String, jid: String) async {
        await backend.notify(TackyWire.Muc.leave(acc: acc, jid: jid))
    }

    /// What the room says it is (its disco#info); `fetched` false until it has answered.
    func mucRoomInfo(_ acc: String, jid: String) async throws -> TackyTypes.MucRoomInfo {
        try await backend.call(TackyWire.Muc.roomInfo(acc: acc, jid: jid))
    }

    /// Everyone with an affiliation: owners, admins and members, one entry per JID.
    func mucMembers(_ acc: String, jid: String) async throws -> [TackyTypes.MucMember] {
        try await backend.call(TackyWire.Muc.members(acc: acc, jid: jid))
    }

    /// One affiliation or role list: `outcast`, `member`, `admin`, `owner`, `moderator`, `participant`.
    func mucGetList(_ acc: String, jid: String, what: String) async throws -> [RoomListItem] {
        try await backend.call(TackyWire.Muc.getList(acc: acc, jid: jid, what: what)).map(RoomListItem.init)
    }

    func mucMyRole(_ acc: String, jid: String) async throws -> String {
        try await backend.call(TackyWire.Muc.myRole(acc: acc, jid: jid))
    }

    func mucMyAffiliation(_ acc: String, jid: String) async throws -> String {
        try await backend.call(TackyWire.Muc.myAffiliation(acc: acc, jid: jid))
    }

    func mucMyOccupantID(_ acc: String, jid: String) async throws -> String {
        try await backend.call(TackyWire.Muc.myOccupantId(acc: acc, jid: jid))
    }

    /// Submit the owner form; `form` is the whole form with the answers in it (`RoomConfigForm.submission`).
    func mucSetConfig(_ acc: String, jid: String, form: TackyArgs) async throws {
        _ = try await backend.request(TackyWire.Muc.setConfig(acc: acc, form: form, jid: jid))
    }

    func mucCancelConfig(_ acc: String, jid: String) async throws {
        _ = try await backend.request(TackyWire.Muc.cancelConfig(acc: acc, jid: jid))
    }

    func mucDestroyRoom(_ acc: String, jid: String, reason: String? = nil, altRoom: String? = nil) async throws {
        _ = try await backend.request(TackyWire.Muc.destroyRoom(
            acc: acc, jid: jid, altRoom: altRoom.flatMap { $0.isEmpty ? nil : $0 }, reason: reason.flatMap { $0.isEmpty ? nil : $0 }
        ))
    }

    /// The room's picture as its owner (XEP-0486); `data == nil` removes it.
    func mucSetAvatar(_ acc: String, jid: String, data: Data?, type: String = "image/png") async throws {
        _ = try await backend.request(TackyWire.Muc.setAvatar(acc: acc, jid: jid, data: data, type: data == nil ? nil : type))
    }

    /// A notify; the outcome is `muc Subject` (or the room's refusal as `muc Error`).
    func mucSetSubject(_ acc: String, jid: String, subject: String) async {
        await backend.notify(TackyWire.Muc.subject(acc: acc, body: subject, jid: jid))
    }

    /// A mediated invite (XEP-0045 §7.8.2), through the room.
    func mucInvite(_ acc: String, jid: String, to: String, reason: String? = nil) async {
        await backend.notify(TackyWire.Muc.invite(acc: acc, jid: jid, to: to, reason: reason.flatMap { $0.isEmpty ? nil : $0 }))
    }

    /// Accept the invite stored at `chat`/`id` (the row id; `-timestamp` left the methods in libtacky 1.3): the room is bookmarked with autojoin.
    func mucAcceptInvite(_ acc: String, chat: String, id: String) async throws {
        _ = try await backend.request(TackyWire.Muc.acceptInvite(acc: acc, chat: chat, id: id))
    }

    func mucDeclineInvite(_ acc: String, chat: String, id: String, reason: String? = nil) async throws {
        _ = try await backend.request(TackyWire.Muc.declineInvite(acc: acc, chat: chat, id: id, reason: reason.flatMap { $0.isEmpty ? nil : $0 }))
    }

    /// `affiliation`: `owner`, `admin`, `member`, `outcast` or `none`, on the bare JID `target`.
    func mucSetAffiliation(_ acc: String, jid: String, target: String, affiliation: String, nick: String? = nil, reason: String? = nil) async throws {
        _ = try await backend.request(TackyWire.Muc.affiliation(
            acc: acc, affiliation: affiliation, jid: jid, target: target,
            nick: nick.flatMap { $0.isEmpty ? nil : $0 }, reason: reason.flatMap { $0.isEmpty ? nil : $0 }
        ))
    }

    /// `role`: `moderator`, `participant`, `visitor` or `none`, on the occupant `nick`.
    func mucSetRole(_ acc: String, jid: String, nick: String, role: String, reason: String? = nil) async throws {
        _ = try await backend.request(TackyWire.Muc.role(acc: acc, jid: jid, nick: nick, role: role, reason: reason.flatMap { $0.isEmpty ? nil : $0 }))
    }

    func mucKick(_ acc: String, jid: String, nick: String, reason: String? = nil) async throws {
        _ = try await backend.request(TackyWire.Muc.kick(acc: acc, jid: jid, nick: nick, reason: reason.flatMap { $0.isEmpty ? nil : $0 }))
    }

    func mucRequestVoice(_ acc: String, jid: String) async {
        await backend.notify(TackyWire.Muc.requestVoice(acc: acc, jid: jid))
    }

    func mucAnswerVoiceRequest(_ acc: String, jid: String, nick: String, requester: String?, allow: Bool) async {
        await backend.notify(TackyWire.Muc.answerVoiceRequest(
            acc: acc, allow: allow, jid: jid, nick: nick, requester: requester.flatMap { $0.isEmpty ? nil : $0 }
        ))
    }

    /// The rooms a MUC service lists, in its order.
    func mucDiscoverRooms(_ acc: String, service: String) async throws -> [DiscoveredRoom] {
        try await backend.call(TackyWire.Muc.discoverRooms(acc: acc, jid: service)).map(DiscoveredRoom.init)
    }
}

// MARK: - bookmarks

extension TackyAPI {
    /// Add or update a bookmark, answered once stored; options left out keep their value.
    func bookmarksSave(_ acc: String, jid: String, autojoin: Bool? = nil, name: String? = nil, nick: String? = nil, password: String? = nil) async throws {
        _ = try await backend.request(TackyWire.Bookmarks.item(
            acc: acc, jid: jid, autojoin: autojoin,
            name: name, nick: nick.flatMap { $0.isEmpty ? nil : $0 }, password: password.flatMap { $0.isEmpty ? nil : $0 }
        ))
    }

    /// Pin or unpin a room in its bookmark (XEP-0469), on every client of the
    /// account that reads it; fails on a room with no bookmark.
    func bookmarksPin(_ acc: String, jid: String, pinned: Bool) async throws {
        _ = try await backend.call(TackyWire.Bookmarks.pin(acc: acc, jid: jid, pinned: pinned))
    }

    /// The nickname new bookmarks get; `""` when none was set.
    func bookmarksDefaultNick(_ acc: String) async throws -> String {
        try await backend.call(TackyWire.Bookmarks.defaultNick(acc: acc))
    }

    /// Join a bookmarked room again with its stored nick and password.
    func bookmarksForceJoin(_ acc: String, jid: String) async {
        await backend.tell(TackyWire.Bookmarks.forceJoin(acc: acc, jid: jid))
    }
}

// MARK: - mucsub (ejabberd)

extension TackyAPI {
    func mucsubSupported(_ acc: String, jid: String) async throws -> Bool {
        try await backend.call(TackyWire.Mucsub.supported(acc: acc, jid: jid))
    }

    func mucsubSubscribe(_ acc: String, jid: String, nick: String, password: String? = nil) async throws {
        _ = try await backend.request(TackyWire.Mucsub.subscribe(acc: acc, jid: jid, nick: nick, password: password.flatMap { $0.isEmpty ? nil : $0 }))
    }

    func mucsubUnsubscribe(_ acc: String, jid: String) async throws {
        _ = try await backend.request(TackyWire.Mucsub.unsubscribe(acc: acc, jid: jid))
    }

    func mucsubSubscribed(_ acc: String, jid: String) async throws -> Bool {
        try await backend.call(TackyWire.Mucsub.subscribed(acc: acc, jid: jid))
    }

    func mucsubSubscribers(_ acc: String, jid: String) async throws -> [TackyTypes.MucSubscriber] {
        try await backend.call(TackyWire.Mucsub.subscribers(acc: acc, jid: jid))
    }
}

// MARK: - OMEMO in rooms

extension TackyAPI {
    /// The checked switch: a room that cannot carry OMEMO is refused with
    /// the reasons as the error text, and nothing changes.
    @discardableResult
    func omemoSetEnabledChecked(_ acc: String, jid: String, enabled: Bool) async throws -> Bool {
        try await backend.call(TackyWire.Omemo.setEnabled(acc: acc, jid: jid, value: enabled))
    }

    func omemoMode(_ acc: String, jid: String) async throws -> TackyTypes.OmemoMode {
        try await backend.call(TackyWire.Omemo.mode(acc: acc, jid: jid))
    }

    func omemoSetMode(_ acc: String, jid: String, mode: TackyTypes.OmemoMode) async throws {
        _ = try await backend.request(TackyWire.Omemo.setMode(acc: acc, jid: jid, mode: mode))
    }

    /// Forget a `compromised` device's old key and take the one it now claims,
    /// only if that is still `fingerprint`, the one the user was shown
    /// (OMEMO FINGERPRINT_MISMATCH otherwise; libtacky alpha8).
    func omemoAcceptIdentity(_ acc: String, jid: String, device: Int, fingerprint: String) async throws {
        _ = try await backend.request(TackyWire.Omemo.acceptIdentity(acc: acc, device: device, jid: jid, fingerprint: fingerprint))
    }
}

// MARK: - groupcall

extension TackyAPI {
    /// Start a call from a chat (a room of its own is made for it); joins an existing one instead.
    /// `allowClear` (libtacky 1.3.0-rc9) only after the user said yes to
    /// "Call without encryption?": a call that cannot be encrypted is
    /// refused without it ({TACKY GROUPCALL ENCRYPTED}, `GroupCallClear`).
    func groupcallStart(_ acc: String, chat: String, video: Bool, allowClear: Bool = false) async throws {
        _ = try await backend.request(TackyWire.Groupcall.start(acc: acc, chat: chat, allowClear: allowClear ? true : nil, video: video))
    }

    /// Join the call held in `room`; `allowClear` as for `groupcallStart`.
    func groupcallJoin(_ acc: String, room: String, video: Bool, allowClear: Bool = false) async throws {
        _ = try await backend.request(TackyWire.Groupcall.join(acc: acc, allowClear: allowClear ? true : nil, jid: room, video: video))
    }

    /// Join the call a stored `call_invite` row points at, which also settles the row; `allowClear` as for `groupcallStart`.
    func groupcallJoin(_ acc: String, chat: String, messageID: String, video: Bool, allowClear: Bool = false) async throws {
        _ = try await backend.request(TackyWire.Groupcall.join(
            acc: acc, allowClear: allowClear ? true : nil, chat: chat, messageId: messageID, video: video
        ))
    }

    /// The user's yes in a call we are in, after a `<Warning>` code
    /// `unsealed` (1.3.0-rc9): every leg refused for want of encryption is
    /// dialled again unencrypted (`join -jid room -allow_clear 1`). `in_call`
    /// (1.3.0-rc11): refused once we are out of that call, where it would join the room afresh.
    func groupcallAllowClear(_ acc: String, room: String) async throws {
        _ = try await backend.request(TackyWire.Groupcall.join(acc: acc, allowClear: true, inCall: true, jid: room))
    }

    func groupcallDecline(_ acc: String, chat: String, id: String) async throws {
        _ = try await backend.request(TackyWire.Groupcall.decline(acc: acc, chat: chat, id: id))
    }

    func groupcallLeave(_ acc: String, room: String) async throws {
        _ = try await backend.request(TackyWire.Groupcall.leave(acc: acc, jid: room))
    }

    func groupcallSetVideo(_ acc: String, room: String, on: Bool) async throws {
        _ = try await backend.request(TackyWire.Groupcall.setVideo(acc: acc, jid: room, on: on))
    }

    func groupcallParticipants(_ acc: String, room: String) async throws -> [TackyTypes.GroupcallParticipant] {
        try await backend.call(TackyWire.Groupcall.participants(acc: acc, jid: room))
    }

    func groupcallStatus(_ acc: String, room: String) async throws -> TackyTypes.GroupcallStatus {
        try await backend.call(TackyWire.Groupcall.status(acc: acc, jid: room))
    }
}

// MARK: - Moderation, CAPTCHA, discovery, the chat list

extension TackyAPI {
    /// Retract someone's message as a room moderator (XEP-0425).
    func messageModerate(_ acc: String, chat: String, id: String, reason: String? = nil) async throws {
        _ = try await backend.request(TackyWire.Message.moderate(acc: acc, chat: chat, id: id, reason: reason.flatMap { $0.isEmpty ? nil : $0 }))
    }

    /// Answer a challenge; a wrong answer is an error with the challenger's text.
    func captchaAnswer(_ acc: String, id: String, values: TackyArgs) async throws {
        _ = try await backend.request(TackyWire.Captcha.answer(acc: acc, id: id, values: values))
    }

    func captchaCancel(_ acc: String, id: String) async {
        await backend.notify(TackyWire.Captcha.cancel(acc: acc, id: id))
    }

    func discoInfo(_ acc: String, jid: String) async throws -> TackyTypes.DiscoInfo {
        try await backend.call(TackyWire.Disco.info(acc: acc, jid: jid))
    }

    func discoItems(_ acc: String, jid: String) async throws -> [TackyTypes.DiscoItem] {
        try await backend.call(TackyWire.Disco.items(acc: acc, jid: jid))
    }

    /// Hide a chat from the conversations until something new arrives (`chatlist close`).
    func chatClose(_ acc: String, jid: String) async {
        await backend.tell(TackyWire.Chatlist.close(acc: acc, jid: jid))
    }

    func chatReopen(_ acc: String, jid: String) async {
        await backend.tell(TackyWire.Chatlist.reopen(acc: acc, jid: jid))
    }
}

// MARK: - Hats (XEP-0317)

extension TackyAPI {
    /// The room's hats.
    func mucHats(_ acc: String, jid: String) async throws -> [TackyTypes.Hat] {
        try await backend.call(TackyWire.Muc.hats(acc: acc, jid: jid))
    }

    /// Who wears which: one entry per address and hat.
    func mucAssignedHats(_ acc: String, jid: String) async throws -> [TackyTypes.Hat] {
        try await backend.call(TackyWire.Muc.assignedHats(acc: acc, jid: jid))
    }

    /// Make a hat, or change the title and colour of the one with that URI.
    func mucCreateHat(_ acc: String, jid: String, title: String, uri: String, hue: Double?) async throws {
        _ = try await backend.call(TackyWire.Muc.createHat(acc: acc, jid: jid, title: title, uri: uri, hue: hue))
    }

    /// Take the hat off everyone and remove it.
    func mucDestroyHat(_ acc: String, jid: String, uri: String) async throws {
        _ = try await backend.call(TackyWire.Muc.destroyHat(acc: acc, jid: jid, uri: uri))
    }

    /// Put the hat on `user` (a bare address), or take it off.
    func mucWearHat(_ acc: String, jid: String, uri: String, user: String, on: Bool) async throws {
        _ = try await backend.call(on
            ? TackyWire.Muc.assignHat(acc: acc, jid: jid, uri: uri, user: user)
            : TackyWire.Muc.unassignHat(acc: acc, jid: jid, uri: uri, user: user))
    }
}
