import Foundation

/// One event about a XEP-0045 room, from the `muc`, `bookmarks`, `mucsub`
/// and room-scoped `omemo` modules, read through the schema's generated
/// argument types. `room` is always the room's bare JID, lowercased, so a
/// screen matches it with one comparison.
enum RoomEvent: Equatable, Sendable {
    case joining(room: String)
    case joined(room: String, nick: String)
    /// We are out of the room; `involuntary` with the status codes when the room put us out.
    case left(room: String, nick: String, involuntary: Bool, codes: [Int])
    /// A refusal or failure, in the room's (or tacky's) words.
    case error(room: String, text: String)
    case presence(room: String, occupant: TackyTypes.Occupant)
    case unavailable(room: String, nick: String, codes: [Int], reason: String)
    case nickChanged(room: String, old: String, new: String, isSelf: Bool)
    case kicked(room: String, nick: String, actor: String, reason: String)
    case banned(room: String, nick: String, actor: String, reason: String)
    /// Said by the room in a message: someone's affiliation (ours while we were out, or an absentee's).
    case affiliationChanged(room: String, target: String, affiliation: String)
    case subject(room: String, nick: String, subject: String)
    case configChanged(room: String, codes: [Int])
    case info(room: String, info: TackyTypes.MucRoomInfo)
    /// Status 201: the service made the room for us; it is locked until configured.
    case created(room: String)
    case destroyed(room: String, altRoom: String, reason: String)
    /// libtacky would have joined the room by itself (an autojoin bookmark)
    /// but its disco#info says it is gone: a destroy's leftover, which a
    /// join would make again, empty (`muc <Gone>`, libtacky 1.2.2).
    case gone(room: String)
    /// The room refused a mediated invitation of ours: whom it was for, the
    /// condition and the room's own words (`muc <InviteFailed>`).
    case inviteFailed(room: String, to: String, error: String, text: String)
    /// A live invitation; the stored `invite` message is what the screens draw.
    case invite(room: String, from: String, reason: String)
    case decline(room: String, from: String, reason: String)
    case voiceRequest(room: String, nick: String, from: String)
    case bookmarkChanged(room: String, action: String)
    /// `error`: the stanza condition of a failed join (`ChatEntry.room_error`).
    case bookmarkState(room: String, state: String, reason: String, error: String = "")
    case subscribed(room: String, nick: String, events: [String])
    case unsubscribed(room: String, reason: String)
    case subscriptionChanged(room: String)
    case subscriberChanged(room: String, user: String, nick: String, subscribed: Bool)
    case omemoStatus(room: String, status: TackyTypes.OmemoRoomStatus)
    case omemoUnreachable(room: String, members: [TackyTypes.OmemoUnreachableMember])

    var room: String {
        switch self {
        case .joining(let room), .joined(let room, _), .left(let room, _, _, _), .error(let room, _),
            .presence(let room, _), .unavailable(let room, _, _, _), .nickChanged(let room, _, _, _),
            .kicked(let room, _, _, _), .banned(let room, _, _, _), .affiliationChanged(let room, _, _),
            .subject(let room, _, _), .configChanged(let room, _), .info(let room, _), .created(let room),
            .destroyed(let room, _, _), .gone(let room), .inviteFailed(let room, _, _, _), .invite(let room, _, _), .decline(let room, _, _),
            .voiceRequest(let room, _, _), .bookmarkChanged(let room, _), .bookmarkState(let room, _, _, _),
            .subscribed(let room, _, _), .unsubscribed(let room, _), .subscriptionChanged(let room),
            .subscriberChanged(let room, _, _, _), .omemoStatus(let room, _), .omemoUnreachable(let room, _):
            return room
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    static func from(_ event: TackyEvent) -> RoomEvent? {
        let room = { (jid: String?) in RoomAddress.room(jid ?? "") }
        switch (event.module, event.name) {
        case ("muc", "Joining"):
            guard let args = event.decode(TackyTypes.MucJoiningEvent.self) else { return nil }
            return .joining(room: room(args.jid))

        case ("muc", "Joined"):
            guard let args = event.decode(TackyTypes.MucJoinedEvent.self) else { return nil }
            return .joined(room: room(args.jid), nick: args.nick ?? "")

        case ("muc", "Left"):
            guard let args = event.decode(TackyTypes.MucLeftEvent.self) else { return nil }
            return .left(room: room(args.jid), nick: args.nick ?? "", involuntary: args.involuntary ?? false, codes: args.codes ?? [])

        case ("muc", "Error"):
            guard let args = event.decode(TackyTypes.MucErrorEvent.self) else { return nil }
            return .error(room: room(args.jid), text: args.error ?? "")

        case ("muc", "Presence"):
            guard let args = event.decode(TackyTypes.MucPresenceEvent.self), var occupant = args.occupant else { return nil }
            if occupant.nick.isEmpty { occupant.nick = args.nick ?? "" }
            return .presence(room: room(args.jid), occupant: occupant)

        case ("muc", "Unavailable"):
            guard let args = event.decode(TackyTypes.MucUnavailableEvent.self) else { return nil }
            return .unavailable(room: room(args.jid), nick: args.nick ?? args.occupant?.nick ?? "", codes: args.codes ?? [], reason: args.reason ?? "")

        case ("muc", "NickChanged"):
            guard let args = event.decode(TackyTypes.MucNickChangedEvent.self) else { return nil }
            return .nickChanged(room: room(args.jid), old: args.oldNick ?? "", new: args.newNick ?? "", isSelf: args.self_ ?? false)

        case ("muc", "Kicked"):
            guard let args = event.decode(TackyTypes.MucKickedEvent.self) else { return nil }
            return .kicked(room: room(args.jid), nick: args.nick ?? "", actor: args.actor ?? "", reason: args.reason ?? "")

        case ("muc", "Banned"):
            guard let args = event.decode(TackyTypes.MucBannedEvent.self) else { return nil }
            return .banned(room: room(args.jid), nick: args.nick ?? "", actor: args.actor ?? "", reason: args.reason ?? "")

        case ("muc", "AffiliationChanged"):
            guard let args = event.decode(TackyTypes.MucAffiliationChangedEvent.self) else { return nil }
            return .affiliationChanged(room: room(args.jid), target: (args.target ?? "").lowercased(), affiliation: args.affiliation ?? "")

        case ("muc", "Subject"):
            guard let args = event.decode(TackyTypes.MucSubjectEvent.self) else { return nil }
            return .subject(room: room(args.jid), nick: args.nick ?? "", subject: args.subject ?? "")

        case ("muc", "ConfigChanged"):
            guard let args = event.decode(TackyTypes.MucConfigChangedEvent.self) else { return nil }
            return .configChanged(room: room(args.jid), codes: args.codes ?? [])

        case ("muc", "RoomInfo"):
            guard let args = event.decode(TackyTypes.MucRoomInfoEvent.self), let info = args.info else { return nil }
            return .info(room: room(args.jid ?? info.jid), info: info)

        case ("muc", "RoomCreated"):
            guard let args = event.decode(TackyTypes.MucRoomCreatedEvent.self) else { return nil }
            return .created(room: room(args.jid))

        case ("muc", "Destroyed"):
            guard let args = event.decode(TackyTypes.MucDestroyedEvent.self) else { return nil }
            return .destroyed(room: room(args.jid), altRoom: RoomAddress.room(args.altRoom ?? ""), reason: args.reason ?? "")

        case ("muc", "Gone"):
            guard let args = event.decode(TackyTypes.MucGoneEvent.self) else { return nil }
            return .gone(room: room(args.jid))

        case ("muc", "InviteFailed"):
            guard let args = event.decode(TackyTypes.MucInviteFailedEvent.self) else { return nil }
            return .inviteFailed(room: room(args.jid), to: args.to, error: args.error, text: args.text)

        case ("muc", "Invite"):
            guard let args = event.decode(TackyTypes.MucInviteEvent.self) else { return nil }
            return .invite(room: room(args.jid), from: args.from ?? "", reason: args.reason ?? "")

        case ("muc", "Decline"):
            guard let args = event.decode(TackyTypes.MucDeclineEvent.self) else { return nil }
            return .decline(room: room(args.jid), from: args.from ?? "", reason: args.reason ?? "")

        case ("muc", "VoiceRequest"):
            guard let args = event.decode(TackyTypes.MucVoiceRequestEvent.self) else { return nil }
            return .voiceRequest(room: room(args.jid), nick: args.nick ?? "", from: args.from ?? "")

        case ("bookmarks", "Changed"):
            guard let args = event.decode(TackyTypes.BookmarksChangedEvent.self), let jid = args.jid, !jid.isEmpty else { return nil }
            return .bookmarkChanged(room: room(jid), action: args.action ?? "")

        case ("bookmarks", "RoomState"):
            guard let args = event.decode(TackyTypes.BookmarksRoomStateEvent.self) else { return nil }
            return .bookmarkState(room: room(args.jid), state: args.state ?? "", reason: args.reason ?? "", error: args.error ?? "")

        case ("mucsub", "Subscribed"):
            guard let args = event.decode(TackyTypes.MucsubSubscribedEvent.self) else { return nil }
            return .subscribed(room: room(args.jid), nick: args.nick, events: args.events)

        case ("mucsub", "Unsubscribed"):
            guard let args = event.decode(TackyTypes.MucsubUnsubscribedEvent.self) else { return nil }
            return .unsubscribed(room: room(args.jid), reason: args.reason)

        case ("mucsub", "Changed"):
            guard let args = event.decode(TackyTypes.MucsubChangedEvent.self) else { return nil }
            return .subscriptionChanged(room: room(args.jid))

        case ("mucsub", "SubscriberChanged"):
            guard let args = event.decode(TackyTypes.MucsubSubscriberChangedEvent.self) else { return nil }
            return .subscriberChanged(room: room(args.jid), user: args.userJid.lowercased(), nick: args.nick, subscribed: args.subscribed)

        case ("omemo", "RoomStatus"):
            guard let args = event.decode(TackyTypes.OmemoRoomStatusEvent.self), let status = args.status else { return nil }
            return .omemoStatus(room: room(args.jid ?? status.jid), status: status)

        case ("omemo", "MembersUnreachable"):
            guard let args = event.decode(TackyTypes.OmemoMembersUnreachableEvent.self) else { return nil }
            return .omemoUnreachable(room: room(args.jid), members: args.members ?? [])

        default:
            return nil
        }
    }
}

/// One `groupcall` event (XEP-0272 Muji). `room` is the call's room, the id
/// every `groupcall` method takes; `chat` the conversation it belongs to,
/// both bare and lowercased (`""` when the backend did not say).
enum GroupCallEvent: Equatable, Sendable {
    case changed(room: String, chat: String, active: Bool, count: Int, joined: Bool)
    /// Someone else's invite, live: the moment to ring. The stored `call_invite` row is the record.
    case invited(room: String, chat: String, from: String, timestamp: Int64, video: Bool)
    case started(room: String, chat: String)
    case startFailed(chat: String, reason: String)
    case joined(room: String, chat: String)
    /// Out of the call, or never got in (`reason` says which).
    case left(room: String, chat: String, reason: String)
    case peerJoined(room: String, nick: String, peer: String, sid: String, video: Bool)
    case peerLeft(room: String, nick: String, peer: String, sid: String, reason: String)
    /// `code` libtacky's word for it (`unsealed`, `unencrypted`, ...), `kind` empty for a Muji call,
    /// `nick` the participant a leg warning is about
    case warning(room: String, reason: String, code: String = "", kind: String = "", nick: String = "")
    case videoPreview(room: String, chat: String, id: String, name: String)
    /// A call's whole frame (`<State>`), at most once per turn and only when it changed; a Muji
    /// call's (`kind` empty) gives each leg's standing and whether something went unencrypted.
    case state(TackyTypes.GroupcallStateEvent)
    /// `<StreamWatch>`: a shared screen we watch in a voice channel's call plays, or no longer.
    case streamWatch(TackyTypes.GroupcallStreamWatchEvent)
    /// `<ScreenShare>`: someone started or stopped sharing a screen.
    case screenShare(TackyTypes.GroupcallScreenShareEvent)

    static func from(_ event: TackyEvent) -> GroupCallEvent? {
        guard event.module == "groupcall" else { return nil }
        let bare = { (jid: String?) in RoomAddress.room(jid ?? "") }
        switch event.name {
        case "Changed":
            guard let args = event.decode(TackyTypes.GroupcallChangedEvent.self) else { return nil }
            return .changed(room: bare(args.jid), chat: bare(args.chat), active: args.active, count: args.count, joined: args.joined)

        case "Invited":
            guard let args = event.decode(TackyTypes.GroupcallInvitedEvent.self) else { return nil }
            return .invited(room: bare(args.jid), chat: bare(args.chat), from: args.from, timestamp: args.timestamp, video: args.video)

        case "Started":
            guard let args = event.decode(TackyTypes.GroupcallStartedEvent.self) else { return nil }
            return .started(room: bare(args.jid), chat: bare(args.chat))

        case "StartFailed":
            guard let args = event.decode(TackyTypes.GroupcallStartFailedEvent.self) else { return nil }
            return .startFailed(chat: bare(args.chat), reason: args.reason)

        case "Joined":
            guard let args = event.decode(TackyTypes.GroupcallJoinedEvent.self) else { return nil }
            return .joined(room: bare(args.jid), chat: bare(args.chat))

        case "Left":
            guard let args = event.decode(TackyTypes.GroupcallLeftEvent.self) else { return nil }
            return .left(room: bare(args.jid), chat: bare(args.chat), reason: args.reason)

        case "PeerJoined":
            guard let args = event.decode(TackyTypes.GroupcallPeerJoinedEvent.self) else { return nil }
            return .peerJoined(room: bare(args.jid), nick: args.nick, peer: args.peer, sid: args.sid, video: args.video)

        case "PeerLeft":
            guard let args = event.decode(TackyTypes.GroupcallPeerLeftEvent.self) else { return nil }
            return .peerLeft(room: bare(args.jid), nick: args.nick, peer: args.peer, sid: args.sid, reason: args.reason)

        case "Warning":
            guard let args = event.decode(TackyTypes.GroupcallWarningEvent.self) else { return nil }
            return .warning(room: bare(args.jid), reason: args.reason, code: args.code ?? "", kind: args.kind ?? "", nick: args.nick ?? "")

        case "State":
            guard let args = event.decode(TackyTypes.GroupcallStateEvent.self) else { return nil }
            return .state(args)

        case "StreamWatch":
            return event.decode(TackyTypes.GroupcallStreamWatchEvent.self).map(GroupCallEvent.streamWatch)

        case "ScreenShare":
            return event.decode(TackyTypes.GroupcallScreenShareEvent.self).map(GroupCallEvent.screenShare)

        case "VideoPreview":
            guard let args = event.decode(TackyTypes.GroupcallVideoPreviewEvent.self) else { return nil }
            return .videoPreview(room: bare(args.jid), chat: bare(args.chat), id: args.id ?? "", name: args.name ?? "")

        default:
            return nil
        }
    }

    /// Whether the event is about the conversation `chat` (a room's bare JID or a contact's).
    func concerns(chat: String) -> Bool {
        let chat = RoomAddress.room(chat)
        switch self {
        case .changed(let room, let own, _, _, _), .invited(let room, let own, _, _, _), .started(let room, let own),
            .joined(let room, let own), .left(let room, let own, _), .videoPreview(let room, let own, _, _):
            return room == chat || own == chat

        case .startFailed(let own, _):
            return own == chat

        case .state(let args):
            return RoomAddress.room(args.jid) == chat || RoomAddress.room(args.chat) == chat

        case .streamWatch(let args):
            return RoomAddress.room(args.jid) == chat

        case .screenShare(let args):
            return RoomAddress.room(args.jid) == chat

        case .peerJoined(let room, _, _, _, _), .peerLeft(let room, _, _, _, _), .warning(let room, _, _, _, _):
            return room == chat
        }
    }
}
