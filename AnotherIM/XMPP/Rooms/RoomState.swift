import Foundation

/// Where we stand with the room: `ChatEntry.room_state`'s words, kept current
/// by the `muc` and `bookmarks` events.
enum RoomPresenceState: Equatable, Sendable {
    case unknown
    case joining
    case joined
    /// A bookmark without autojoin, or we left.
    case idle
    case disconnected
    /// The room refused us, in its words.
    case error(String)

    init(wire state: String, reason: String) {
        switch state.lowercased() {
        case "joined": self = .joined
        case "joining": self = .joining
        case "idle", "left": self = .idle
        case "disconnected": self = .disconnected
        case "error": self = .error(reason)
        default: self = .unknown
        }
    }
}

/// Why we are out of the room against our will (XEP-0045 status codes).
enum RoomExit: Equatable, Sendable {
    case kicked(actor: String, reason: String)
    case banned(actor: String, reason: String)
    case destroyed(reason: String, altRoom: String)
    /// 321: our membership was taken away in a members-only room.
    case membershipRevoked
    /// 322: the room became members-only and we are not one.
    case becameMembersOnly
    /// 332: the service is shutting down.
    case serviceShutdown

    init?(codes: [Int]) {
        // 333: a technical removal (the service lost us), not anyone's act: we just rejoin.
        if codes.contains(333) { return nil }
        if codes.contains(301) {
            self = .banned(actor: "", reason: "")
        } else if codes.contains(307) {
            self = .kicked(actor: "", reason: "")
        } else if codes.contains(321) {
            self = .membershipRevoked
        } else if codes.contains(322) {
            self = .becameMembersOnly
        } else if codes.contains(332) {
            self = .serviceShutdown
        } else {
            return nil
        }
    }
}

/// Something worth a toast, once; `id` tells a repeat from the same one seen again.
struct RoomNotice: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case declined(from: String, reason: String)
        case subjectChanged(by: String)
        case callFailed(reason: String)
        case callWarning(reason: String)
        /// A refusal while we stay in the room (a nick taken, a presence refused).
        case refused(String)
        /// The room refused our mediated invitation of `to`, `why` in its
        /// words or its condition's (anotherim-js state/muc-room.ts
        /// `watchInviteRefusals`).
        case inviteRefused(to: String, why: String)
    }

    let id: Int
    let kind: Kind
}

struct RoomVoiceRequest: Equatable, Sendable, Identifiable {
    let nick: String
    /// The requester's real JID, when the room named it.
    let from: String

    var id: String { nick }
}

/// The room's group call as the room events show it.
struct RoomCallState: Equatable, Sendable {
    /// The call's own room (a hosted call has one apart from the chat).
    var room = ""
    var active = false
    var count = 0
    var joined = false
    /// A Muji call of ours that went partly unencrypted on the user's yes
    /// (`<State>`'s `unencrypted`, libtacky 1.3.0-rc9): said for the rest of the call.
    var unencrypted = false
    /// each participant's leg by nick, from `<State>`: the call screen reads them again when one moves
    var legs: [String: String] = [:]
}

/// Everything a group chat screen draws about its room, folded from the
/// backend's answers and events (GROUPCHATS-SPEC.md §2). A plain value: the
/// view model owns one, feeds it, and publishes it; nothing here talks to
/// the backend or touches the message list (§0: a room event never rebuilds
/// the rows).
struct RoomState: Equatable, Sendable {
    /// The room's bare JID.
    let room: String
    /// Our account's bare JID, to tell our own affiliation change from others'.
    let account: String

    var me = RoomSelf()
    var presence: RoomPresenceState = .unknown
    var exit: RoomExit?
    /// The stanza condition of the last refused join (`ChatEntry.room_error`),
    /// "" when none was given; meaningful while `presence` is `.error`.
    var joinCondition = ""
    var info: TackyTypes.MucRoomInfo?
    var subject = ""
    /// The subject arrived once: a later change is news.
    var subjectKnown = false
    /// Present occupants by nick.
    var occupants: [String: TackyTypes.Occupant] = [:]
    /// Everyone with an affiliation; `nil` until `muc members` answered.
    var members: [TackyTypes.MucMember]? {
        get { memberList }
        set {
            memberList = newValue
            indexMembers()
        }
    }
    /// The ban list; `nil` until `muc get_list outcast` answered.
    var outcasts: [RoomListItem]? {
        get { outcastList }
        set {
            outcastList = newValue
            outcastJIDs = Set(newValue?.map(\.jid) ?? [])
        }
    }
    private var memberList: [TackyTypes.MucMember]?
    /// lowercased bare jid to its first place in `members`
    private var memberIndex: [String: Int] = [:]
    private var outcastList: [RoomListItem]?
    private var outcastJIDs = Set<String>()
    /// The room's OMEMO as libtacky says it; the screens read `omemo`.
    var omemoStatus: TackyTypes.OmemoRoomStatus?
    /// The row's word on a lobby we encrypted in that is now in the clear (`ChatEntry.muxLobbyChoice`).
    private(set) var lobbyChoice = ""
    /// The room's OMEMO; a lobby that waits for the user's word is no channel to them but a room that can no longer be
    /// encrypted (`isHeld`).
    var omemo: TackyTypes.OmemoRoomStatus? {
        var status = omemoStatus
        if lobbyChoice == "required" { status?.channel = false }
        return status
    }
    /// such a lobby: what is written there waits for the user's word
    var waitsForLobbyChoice: Bool {
        omemo?.isHeld == true && omemoStatus?.channel == true
    }
    /// The reasons an encrypted room stopped being encrypted, until it is again.
    var encryptionLost: [String]?
    var call = RoomCallState()
    /// The MUC/Sub nick we follow the room under; `nil` when not subscribed.
    var subscription: String?
    var bookmarked: Bool?
    var voiceRequests: [RoomVoiceRequest] = []
    /// Who is typing, and since when (XEP-0085 `composing`).
    var typing: [String: Date] = [:]
    var notice: RoomNotice?
    /// What the view model should read again: an event said it changed without saying how.
    var stale: Set<Stale> = []

    enum Stale: Hashable, Sendable {
        case members
        case outcasts
        case subscription
    }

    static let typingTimeout: TimeInterval = 30

    init(room: String, account: String) {
        self.room = RoomAddress.room(room)
        self.account = account.lowercased()
    }

    // MARK: Derived

    var abilities: RoomAbilities {
        RoomAbilities(me: me, info: exit == nil ? info : nil)
    }

    /// Occupants, highest rank first, then by nick.
    var sortedOccupants: [TackyTypes.Occupant] {
        occupants.values.sorted { lhs, rhs in
            let left = RoomRank(affiliation: lhs.affiliation ?? "", role: lhs.role ?? "")
            let right = RoomRank(affiliation: rhs.affiliation ?? "", role: rhs.role ?? "")
            if left != right { return left > right }
            return lhs.nick.localizedCaseInsensitiveCompare(rhs.nick) == .orderedAscending
        }
    }

    /// Who is typing now, oldest first, ourselves left out.
    func typingNicks(now: Date) -> [String] {
        typing.filter { $0.key != me.nick && now.timeIntervalSince($0.value) < Self.typingTimeout }
            .sorted { $0.value < $1.value }
            .map(\.key)
    }

    /// The occupant whose messages carry `nick`, when present.
    func occupant(nick: String) -> TackyTypes.Occupant? {
        occupants[nick]
    }

    /// Everyone the `@` autocomplete can offer.
    var mentionCandidates: [MentionCandidate] {
        var out = occupants.values.map {
            MentionCandidate(nick: $0.nick, jid: bare($0.jid ?? ""), rank: RoomRank(affiliation: $0.affiliation ?? "", role: $0.role ?? ""), isPresent: true)
        }
        let present = Set(out.map(\.jid).filter { !$0.isEmpty })
        for member in members ?? [] where !present.contains(member.jid.lowercased()) {
            guard let nick = member.nick, !nick.isEmpty, occupants[nick] == nil else { continue }
            out.append(MentionCandidate(nick: nick, jid: member.jid.lowercased(), rank: RoomRank(affiliation: member.affiliation, role: ""), isPresent: false))
        }
        return out
    }

    // MARK: Folding

    /// Fold one room event in; whether anything changed.
    @discardableResult
    mutating func apply(_ event: RoomEvent, now: Date = Date()) -> Bool {
        guard event.room == room else { return false }
        // an occupant's presence says itself what changed: a copy and a compare of the whole state per presence
        // made a big room's join quadratic
        if let changed = applyOccupant(event) { return changed }
        let before = self
        switch event {
        case .joining:
            presence = .joining

        case .joined(_, let nick):
            presence = .joined
            exit = nil
            if !nick.isEmpty { me.nick = nick }
            // Our own presence may have come in before the room said it took us.
            if let mine = occupants[me.nick] { adoptOwnPresence(mine) }

        case .left(_, _, let involuntary, let codes):
            if involuntary, exit == nil {
                exit = RoomExit(codes: codes)
            }
            leaveRoom()

        case .error(_, let text):
            // muc says <Error> for any refused presence, a nick change in a
            // room we stay in too: that is news, not an exit.
            if isInRoom {
                notify(.refused(text))
            } else {
                presence = .error(text)
                // libtacky's word here is the condition where it has one; an unknown one reads as words.
                joinCondition = text
            }

        case .presence:
            // folded above
            break

        case .unavailable(_, _, let codes, _):
            // ours: anyone else's is folded above
            if exit == nil { exit = RoomExit(codes: codes) }
            leaveRoom()

        case .nickChanged(_, let old, let new, let isSelf):
            renameOccupant(old: old, new: new)
            if isSelf || (!me.nick.isEmpty && old == me.nick) {
                me.nick = new
            }

        case .kicked(_, let nick, let actor, let reason):
            applyRemoval(nick: nick, exit: .kicked(actor: actor, reason: reason))

        case .banned(_, let nick, let actor, let reason):
            applyRemoval(nick: nick, exit: .banned(actor: actor, reason: reason))

        case .affiliationChanged(_, let target, let affiliation):
            applyAffiliation(target: target, affiliation: affiliation, nick: nil)

        case .subject(_, let nick, let subject):
            if subjectKnown, subject != self.subject, !nick.isEmpty {
                notify(.subjectChanged(by: nick))
            }
            self.subject = subject
            subjectKnown = true

        case .configChanged:
            break

        case .info(_, let info):
            self.info = info

        case .created, .invite, .subscriberChanged:
            break

        case .destroyed(_, let altRoom, let reason):
            exit = .destroyed(reason: reason, altRoom: altRoom)
            bookmarked = false
            leaveRoom()

        case .gone, .inviteFailed:
            applyEnding(event)

        case .decline(_, let from, let reason):
            notify(.declined(from: from, reason: reason))

        case .voiceRequest(_, let nick, let from):
            if !voiceRequests.contains(where: { $0.nick == nick }) {
                voiceRequests.append(RoomVoiceRequest(nick: nick, from: from))
            }

        case .bookmarkChanged(_, let action):
            bookmarked = !["remove", "removed", "retract", "retracted", "delete", "deleted"].contains(action.lowercased())

        case .bookmarkState(_, let state, let reason, let error):
            let mapped = RoomPresenceState(wire: state, reason: reason)
            if case .error = mapped, isInRoom { break }
            if case .error = mapped { joinCondition = error }
            if mapped != .unknown { presence = mapped }
            if mapped == .joined { exit = nil }

        case .subscribed(_, let nick, _):
            subscription = nick

        case .unsubscribed:
            subscription = nil

        case .subscriptionChanged:
            stale.insert(.subscription)

        case .omemoStatus(_, let status):
            applyOMEMO(status)

        case .omemoUnreachable(_, let unreachable):
            omemoStatus?.unreachable = unreachable
        }
        return self != before
    }

    /// A kick or a ban: our own ends the stay, anyone else's just leaves the
    /// list; a ban also makes the member and outcast lists stale.
    private mutating func applyRemoval(nick: String, exit removal: RoomExit) {
        if nick == me.nick, !nick.isEmpty {
            exit = removal
            leaveRoom()
            return
        }
        occupants[nick] = nil
        typing[nick] = nil
        guard case .banned = removal else { return }
        if members != nil { stale.insert(.members) }
        if outcasts != nil { stale.insert(.outcasts) }
    }

    /// Fold a `groupcall` event about this room (or a call started from it).
    @discardableResult
    mutating func apply(_ event: GroupCallEvent) -> Bool {
        // A hosted call's own events name only its room, not the chat it came from.
        guard event.concerns(chat: room) || (!call.room.isEmpty && event.concerns(chat: call.room)) else { return false }
        let before = self
        switch event {
        case .changed(let callRoom, _, let active, let count, let joined):
            let unencrypted = joined && callRoom == call.room && call.unencrypted
            let legs = joined && callRoom == call.room ? call.legs : [:]
            call = RoomCallState(room: callRoom, active: active, count: count, joined: joined, unencrypted: unencrypted, legs: legs)

        case .started(let callRoom, _):
            call.room = callRoom

        case .joined(let callRoom, _):
            call.room = callRoom
            call.joined = true
            call.active = true
            call.count = max(call.count, 1)

        case .left:
            call.joined = false
            call.unencrypted = false
            call.legs = [:]

        case .startFailed(_, let reason):
            notify(.callFailed(reason: reason))

        case .warning(_, let reason):
            notify(.callWarning(reason: reason))

        case .state(let args) where (args.kind ?? "").isEmpty:
            // A Muji call's whole frame: its `unencrypted` and how each leg stands are folded here.
            call.unencrypted = args.phase != "ended" && (args.unencrypted ?? false)
            call.legs = Dictionary(args.participants.map { ($0.nick, $0.leg) }, uniquingKeysWith: { _, last in last })

        case .invited, .peerJoined, .peerLeft, .videoPreview, .state, .streamWatch, .screenShare:
            break
        }
        return self != before
    }

    /// The chat row's word on the join (`room_state`, `room_reason`) and on a lobby's encryption.
    @discardableResult
    mutating func apply(entry: ChatEntry) -> Bool {
        let choiceChanged = lobbyChoice != entry.muxLobbyChoice
        lobbyChoice = entry.muxLobbyChoice
        let mapped = RoomPresenceState(wire: entry.roomState, reason: entry.roomReason)
        if case .error = mapped, isInRoom { return choiceChanged }
        var condition = joinCondition
        if case .error = mapped { condition = entry.roomError }
        guard mapped != .unknown, mapped != presence || condition != joinCondition else { return choiceChanged }
        joinCondition = condition
        presence = mapped
        if mapped == .joined { exit = nil }
        return true
    }

    /// `message ChatState` from an occupant.
    @discardableResult
    mutating func noteChatState(nick: String, state: String, now: Date = Date()) -> Bool {
        guard !nick.isEmpty, nick != me.nick else { return false }
        let before = typing
        if state == "composing" {
            typing[nick] = now
        } else {
            typing[nick] = nil
        }
        return typing != before
    }

    /// We are in the room now: joined, with a role.
    var isInRoom: Bool {
        presence == .joined && me.isPresent && exit == nil
    }

    /// Answered or withdrawn: the request leaves the list.
    mutating func resolveVoiceRequest(nick: String) {
        voiceRequests.removeAll { $0.nick == nick }
    }

    // MARK: Private

    private mutating func notify(_ kind: RoomNotice.Kind) {
        notice = RoomNotice(id: (notice?.id ?? 0) + 1, kind: kind)
    }

    private mutating func leaveRoom() {
        presence = .idle
        occupants.removeAll()
        typing.removeAll()
        voiceRequests.removeAll()
        me.role = ""
    }

    private mutating func adoptOwnPresence(_ occupant: TackyTypes.Occupant) {
        if let role = occupant.role, !role.isEmpty { me.role = role }
        if let affiliation = occupant.affiliation, !affiliation.isEmpty { me.affiliation = affiliation }
        if let occupantID = occupant.occupantId, !occupantID.isEmpty { me.occupantID = occupantID }
    }

    private mutating func renameOccupant(old: String, new: String) {
        guard !old.isEmpty, !new.isEmpty, old != new else { return }
        if var occupant = occupants.removeValue(forKey: old) {
            occupant.nick = new
            occupants[new] = occupant
        }
        if let since = typing.removeValue(forKey: old) {
            typing[new] = since
        }
        if let index = voiceRequests.firstIndex(where: { $0.nick == old }) {
            voiceRequests[index] = RoomVoiceRequest(nick: new, from: voiceRequests[index].from)
        }
    }

    private mutating func applyOMEMO(_ status: TackyTypes.OmemoRoomStatus) {
        let before = omemoStatus
        omemoStatus = status
        if status.enabled || status.eligible {
            encryptionLost = nil
        } else if before?.enabled == true || before?.eligible == true {
            encryptionLost = status.reasons
        }
    }

    private func bare(_ jid: String) -> String {
        String(jid.split(separator: "/", maxSplits: 1).first ?? Substring(jid)).lowercased()
    }
}

// MARK: Occupants and affiliations

extension RoomState {
    /// An occupant's presence or another's leave folded in, whether it changed anything; `nil` for any other event.
    fileprivate mutating func applyOccupant(_ event: RoomEvent) -> Bool? {
        switch event {
        case .presence(_, let occupant):
            return applyPresence(occupant)

        case .unavailable(_, let nick, let codes, _) where !codes.contains(110) && (me.nick.isEmpty || nick != me.nick):
            let left = occupants.removeValue(forKey: nick) != nil
            return typing.removeValue(forKey: nick) != nil || left

        default:
            return nil
        }
    }

    private mutating func applyPresence(_ occupant: TackyTypes.Occupant) -> Bool {
        let nick = occupant.nick
        guard !nick.isEmpty else { return false }
        let changed = occupants.updateValue(occupant, forKey: nick) != occupant
        if nick == me.nick {
            let before = (me, presence)
            adoptOwnPresence(occupant)
            if presence != .joined, me.isPresent { presence = .joined }
            return changed || me != before.0 || presence != before.1
        } else if let jid = occupant.jid, !jid.isEmpty, let affiliation = occupant.affiliation {
            return applyAffiliation(target: bare(jid), affiliation: affiliation, nick: nick) || changed
        }
        return changed
    }

    @discardableResult
    private mutating func applyAffiliation(target: String, affiliation: String, nick: String?) -> Bool {
        let target = target.lowercased()
        let word = affiliation.lowercased()
        guard !target.isEmpty else { return false }
        var changed = false
        if target == account, me.affiliation != word {
            me.affiliation = word
            changed = true
        }
        if memberList != nil {
            let index = memberIndex[target]
            if ["owner", "admin", "member"].contains(word) {
                let entry = TackyTypes.MucMember(affiliation: word, jid: target, nick: nick ?? index.flatMap { memberList?[$0].nick })
                if let index {
                    if memberList?[index] != entry {
                        memberList?[index] = entry
                        changed = true
                    }
                } else {
                    memberIndex[target] = memberList?.count
                    memberList?.append(entry)
                    changed = true
                }
            } else if let index {
                memberList?.remove(at: index)
                indexMembers()
                changed = true
            }
        }
        if var list = outcastList, word == "outcast" || outcastJIDs.contains(target) {
            list.removeAll { $0.jid == target }
            if word == "outcast" { list.append(RoomListItem(jid: target, affiliation: "outcast")) }
            changed = changed || list != outcastList
            outcasts = list
        }
        return changed
    }

    private mutating func indexMembers() {
        memberIndex = [:]
        for (index, member) in (memberList ?? []).enumerated() where memberIndex[member.jid.lowercased()] == nil {
            memberIndex[member.jid.lowercased()] = index
        }
    }
}

// MARK: Refusals and ends

extension RoomState {
    /// Why the last join was refused, while it stands: by its stanza
    /// condition where libtacky gave one, else by its words.
    var joinFailure: RoomJoinError? {
        guard case .error(let text) = presence else { return nil }
        return RoomJoinError(condition: joinCondition, text: text)
    }

    /// The room is no more (destroyed, or found gone) and we are not on our
    /// way back in: a join would make it again, empty (anotherim-js
    /// state/chat-actions.ts `roomGate`).
    var isDestroyed: Bool {
        guard case .destroyed = exit else { return false }
        return presence != .joined && presence != .joining
    }

    /// The words for a room's refusal of an invitation: its own text where
    /// it gave one, else its condition read aloud (anotherim-js
    /// state/muc-room.ts `inviteRefusalText`).
    static func inviteRefusalText(error: String, text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return text }
        switch error {
        case "not-allowed", "forbidden":
            return String(localized: "Rooms.invite.refused.notAllowed", defaultValue: "This group does not let you invite people")

        case "item-not-found":
            return String(localized: "Rooms.invite.refused.gone", defaultValue: "The group is gone")

        case "bad-request", "jid-malformed":
            return String(localized: "Rooms.invite.refused.badAddress", defaultValue: "That address is not valid")

        default:
            return error.isEmpty || error == "unknown" ? String(localized: "Rooms.invite.refused.other", defaultValue: "Refused") : error
        }
    }

    /// `<Gone>`: the room ended unless we are in (a `<Gone>` after a
    /// `<Destroyed>` keeps the venue the destroy named, anotherim-js
    /// state/destroyed-rooms.ts); `<InviteFailed>`: a notice.
    fileprivate mutating func applyEnding(_ event: RoomEvent) {
        switch event {
        case .gone:
            if !isInRoom, !isDestroyed { exit = .destroyed(reason: "", altRoom: "") }

        case .inviteFailed(_, let to, let error, let text):
            notify(.inviteRefused(to: to, why: Self.inviteRefusalText(error: error, text: text)))

        default:
            break
        }
    }
}
