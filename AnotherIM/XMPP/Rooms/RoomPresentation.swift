import Foundation

/// The words and choices a group chat's screens show, worked out from a
/// `RoomState` alone (GROUPCHATS-SPEC.md §4, §5), so each rule is tested
/// without a view.
enum RoomPresentation {
    // MARK: Header

    /// "Anna is typing", "Anna and Ben are typing", "3 people are typing".
    static func typingLine(_ nicks: [String]) -> String? {
        switch nicks.count {
        case 0:
            return nil

        case 1:
            return String(localized: "Rooms.typing.one", defaultValue: "\(nicks[0]) is typing")

        case 2:
            return String(localized: "Rooms.typing.two", defaultValue: "\(nicks[0]) and \(nicks[1]) are typing")

        default:
            return String(localized: "Rooms.typing.many", defaultValue: "\(nicks.count) people are typing")
        }
    }

    /// The line under the room's name: typing, then the join state, then the head count.
    /// `short`: for a narrow header, who is online without the members.
    static func subtitle(_ state: RoomState, now: Date, isOnline: Bool, ignored: RoomIgnored = RoomIgnored(), short: Bool = false) -> String {
        if let typing = typingLine(state.typingNicks(now: now)) {
            return typing
        }
        // Said whether or not the account is connected: nothing brings it back.
        if state.isDestroyed {
            return String(localized: "Rooms.status.destroyed", defaultValue: "This group was deleted")
        }
        if !isOnline {
            return String(localized: "Rooms.status.offline", defaultValue: "Not connected")
        }
        switch state.presence {
        case .joining:
            return String(localized: "Rooms.status.joining", defaultValue: "Joining…")

        case .disconnected:
            return String(localized: "Rooms.status.offline", defaultValue: "Not connected")

        case .error:
            return String(localized: "Rooms.status.error", defaultValue: "Not joined")

        case .idle where state.exit == nil:
            return String(localized: "Rooms.status.notJoined", defaultValue: "You are not in this group")

        default:
            break
        }
        if state.exit != nil {
            return String(localized: "Rooms.status.notJoined", defaultValue: "You are not in this group")
        }
        // the ignored are not counted, as the members page sets them apart (room-headcount.ts)
        let online = ignored.isEmpty ? state.occupants.count : state.occupants.values.count { !isIgnored($0, in: state, ignored) }
        let total = max(state.members?.count ?? state.info?.occupants ?? 0, 0)
        if !short, let members = state.members, state.info?.membersOnly == true, members.count >= state.occupants.count {
            let count = ignored.isEmpty ? members.count : members.count { !isIgnored($0, in: state, ignored) }
            return String(localized: "Rooms.status.members", defaultValue: "\(count) members, \(online) online")
        }
        if state.occupants.isEmpty, total > 0 {
            return String(localized: "Rooms.status.people", defaultValue: "\(total) people")
        }
        return String(localized: "Rooms.status.online", defaultValue: "\(online) online")
    }

    private static func isIgnored(_ occupant: TackyTypes.Occupant, in state: RoomState, _ ignored: RoomIgnored) -> Bool {
        occupant.nick != state.me.nick
            && ignored.contains(jid: bareJID(of: occupant), nick: occupant.nick, occupantID: occupant.occupantId ?? "")
    }

    /// a member by who they are in the room now, if they are
    private static func isIgnored(_ member: TackyTypes.MucMember, in state: RoomState, _ ignored: RoomIgnored) -> Bool {
        let jid = member.jid.lowercased()
        guard jid != state.account else { return false }
        if let occupant = state.occupants.values.first(where: { bareJID(of: $0) == jid }) { return isIgnored(occupant, in: state, ignored) }
        return ignored.contains(jid: jid, nick: member.nick ?? "", occupantID: "")
    }

    private static func bareJID(of occupant: TackyTypes.Occupant) -> String {
        (occupant.jid ?? "").split(separator: "/", maxSplits: 1).first.map { String($0).lowercased() } ?? ""
    }

    // MARK: Banners

    /// The one strip above the history (§5.4), highest priority first. A
    /// refused join is not one of them: the gate over the composer says why
    /// and offers the way back in (`gate`).
    enum Banner: Equatable, Sendable {
        case exit(RoomExit)
        case encryptionHeld
        case notSent(members: [TackyTypes.OmemoUnreachableMember])
        case encryptionLost(reasons: [String])
        case call(count: Int, joined: Bool)
        case subject(String)
    }

    static func banner(_ state: RoomState, showsSubject: Bool = true) -> Banner? {
        if let exit = state.exit {
            return .exit(exit)
        }
        if state.omemo?.isHeld == true {
            return .encryptionHeld
        }
        if let omemo = state.omemo, omemo.enabled, !omemo.unreachable.isEmpty {
            return .notSent(members: omemo.unreachable)
        }
        if let reasons = state.encryptionLost {
            return .encryptionLost(reasons: reasons)
        }
        // swiftlint:disable:next empty_count
        if state.call.active, state.call.count > 0 {
            return .call(count: state.call.count, joined: state.call.joined)
        }
        let subject = state.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        if showsSubject, !subject.isEmpty {
            return .subject(subject)
        }
        return nil
    }

    static func exitMessage(_ exit: RoomExit) -> String {
        switch exit {
        case .kicked(let actor, let reason):
            return described(
                actor.isEmpty
                    ? String(localized: "Rooms.exit.kicked", defaultValue: "You were removed from the group")
                    : String(localized: "Rooms.exit.kickedBy", defaultValue: "\(actor) removed you from the group"),
                reason: reason
            )

        case .banned(let actor, let reason):
            return described(
                actor.isEmpty
                    ? String(localized: "Rooms.exit.banned", defaultValue: "You were banned from the group")
                    : String(localized: "Rooms.exit.bannedBy", defaultValue: "\(actor) banned you from the group"),
                reason: reason
            )

        case .destroyed(let reason, _):
            return described(String(localized: "Rooms.exit.destroyed", defaultValue: "The group was deleted"), reason: reason)

        case .membershipRevoked:
            return String(localized: "Rooms.exit.membershipRevoked", defaultValue: "You are no longer a member of this group")

        case .becameMembersOnly:
            return String(localized: "Rooms.exit.membersOnly", defaultValue: "The group is now for members only")

        case .serviceShutdown:
            return String(localized: "Rooms.exit.shutdown", defaultValue: "The group service is shutting down")
        }
    }

    static func described(_ text: String, reason: String) -> String {
        let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        return reason.isEmpty ? text : "\(text). \(reason)"
    }

    // MARK: Encryption (§4)

    enum EncryptionIndicator: Equatable, Sendable {
        /// Checking: never joined, or the room has not described itself.
        case checking
        case encrypted(partial: Bool)
        case disabledByUser
        case held(reasons: [String])
        case unavailable(reasons: [String])
    }

    static func encryptionIndicator(_ status: TackyTypes.OmemoRoomStatus?) -> EncryptionIndicator {
        guard let status else { return .checking }
        if status.isPending { return .checking }
        if status.isHeld { return .held(reasons: status.reasons) }
        guard status.eligible else { return .unavailable(reasons: status.reasons) }
        guard status.enabled else { return .disabledByUser }
        return .encrypted(partial: status.memberList != "complete" && !status.memberList.isEmpty)
    }

    static func encryptionSummary(_ status: TackyTypes.OmemoRoomStatus?) -> String {
        switch encryptionIndicator(status) {
        case .checking:
            return String(localized: "Rooms.omemo.checking", defaultValue: "Checking the group…")

        case .encrypted(let partial):
            let count = status?.members.count ?? 0
            let base = String(localized: "Rooms.omemo.encrypted", defaultValue: "Messages are end-to-end encrypted for \(count) members")
            return partial ? base + ". " + memberListNote(status?.memberList ?? "") : base

        case .disabledByUser:
            return String(localized: "Rooms.omemo.disabled", defaultValue: "You turned encryption off for this group")

        case .held(let reasons):
            return reasons.map(reasonText).joined(separator: ". ")

        case .unavailable(let reasons) where reasons.contains("gateway"):
            return "\(OMEMOChatWords.bridged). \(reasonText("gateway"))"

        case .unavailable(let reasons) where reasons.contains("clear_channel"):
            return reasonText("clear_channel")

        case .unavailable(let reasons):
            let why = reasons.map(reasonText).joined(separator: ". ")
            let base = String(localized: "Rooms.omemo.unavailable", defaultValue: "End-to-end encryption is not available")
            return why.isEmpty ? base : "\(base). \(why)"
        }
    }

    /// a group that was encrypted and can no longer be (omemo-room.ts `roomHeldLine`)
    static var heldLine: String {
        String(localized: "Rooms.omemo.held", defaultValue: "This group can no longer be encrypted, so nothing is sent")
    }

    static func memberListNote(_ memberList: String) -> String {
        switch memberList {
        case "partial":
            return String(localized: "Rooms.omemo.list.partial", defaultValue: "The member list is incomplete: some members may not be able to read your messages")

        case "presence":
            return String(localized: "Rooms.omemo.list.presence", defaultValue: "The member list was taken from who is in the group now")

        case "pending":
            return String(localized: "Rooms.omemo.list.pending", defaultValue: "The member list is still being fetched")

        case "none":
            return String(localized: "Rooms.omemo.list.none", defaultValue: "The server does not show the member list")

        default:
            return ""
        }
    }

    /// Why a room cannot use OMEMO (`OmemoRoomStatus.reasons`).
    static func reasonText(_ reason: String) -> String {
        switch reason {
        case "not_members_only":
            return String(localized: "Rooms.omemo.reason.notMembersOnly", defaultValue: "Anyone may join, so the readers are not known")

        case "anonymous":
            return String(localized: "Rooms.omemo.reason.anonymous", defaultValue: "The group hides its members' addresses")

        case "gateway":
            return String(localized: "Rooms.omemo.reason.gateway", defaultValue: "Its gateway reads the messages to pass them on")

        case "clear_channel":
            return String(localized: "Rooms.omemo.reason.clearChannel", defaultValue: "This channel was made without end-to-end encryption")

        case "unknown":
            return String(localized: "Rooms.omemo.reason.unknown", defaultValue: "The group has not said what it is yet")

        default:
            return reason
        }
    }

    /// Why a member stopped an encrypted send (`OmemoUnreachableMember.reason`).
    static func unreachableText(_ reason: String) -> String {
        switch reason {
        case "no_devices":
            return String(localized: "Rooms.omemo.unreachable.noDevices", defaultValue: "has no device with encryption")

        case "no_common_profile":
            return String(localized: "Rooms.omemo.unreachable.noCommonProfile", defaultValue: "uses an incompatible encryption version")

        case "no_usable_device":
            return String(localized: "Rooms.omemo.unreachable.noUsableDevice", defaultValue: "trust one of their keys")

        case "downgrade":
            return String(localized: "Rooms.omemo.unreachable.downgrade", defaultValue: "a device stopped announcing OMEMO 2")

        default:
            return reason
        }
    }

    /// "Not sent: it could not be encrypted for Anna (has no device…), Ben (…)".
    static func notSentLine(_ members: [TackyTypes.OmemoUnreachableMember], name: (String) -> String) -> String {
        let list = members.map { "\(name($0.jid)) (\(unreachableText($0.reason)))" }.joined(separator: ", ")
        return String(localized: "Rooms.omemo.notSent", defaultValue: "Not sent: it could not be encrypted for \(list)")
    }

    // MARK: Members (§5.6)

    enum MemberSection: Int, CaseIterable, Sendable {
        case owners
        case admins
        case moderators
        case participants
        case visitors
        case offline
        /// The people this account blocks or has hidden here, whatever their rank, dimmed at the
        /// bottom (anotherim-js state/muc-room.ts `memberSections`).
        case ignored
    }

    /// One row of the member list: a present occupant, or a member who is out.
    struct MemberRow: Equatable, Sendable, Identifiable {
        let nick: String
        let jid: String
        let rank: RoomRank
        let affiliation: String
        let role: String
        let show: String
        let status: String
        let isSelf: Bool
        let occupant: TackyTypes.Occupant?
        let member: TackyTypes.MucMember?

        var id: String { occupant != nil ? "o:\(nick)" : "m:\(jid)" }
        var displayName: String { nick.isEmpty ? (jid.split(separator: "@").first.map(String.init) ?? jid) : nick.withoutInvisibleControls }
    }

    /// One section of the member list and its rows.
    typealias MemberGroup = (section: MemberSection, rows: [MemberRow])

    static func memberSections(_ state: RoomState, query: String, ignored: RoomIgnored = RoomIgnored()) -> [MemberGroup] {
        var rows: [MemberRow] = state.occupants.values.map { occupant in
            let jid = bareJID(of: occupant)
            return MemberRow(
                nick: occupant.nick, jid: jid,
                rank: RoomRank(affiliation: occupant.affiliation ?? "", role: occupant.role ?? ""),
                affiliation: occupant.affiliation ?? "", role: occupant.role ?? "",
                show: occupant.show ?? "", status: occupant.status ?? "",
                isSelf: occupant.nick == state.me.nick, occupant: occupant, member: nil
            )
        }
        let present = Set(rows.map(\.jid).filter { !$0.isEmpty })
        for member in state.members ?? [] where !present.contains(member.jid.lowercased()) {
            rows.append(MemberRow(
                nick: member.nick ?? "", jid: member.jid.lowercased(),
                rank: RoomRank(affiliation: member.affiliation, role: ""), affiliation: member.affiliation, role: "",
                show: "", status: "", isSelf: member.jid.lowercased() == state.account, occupant: nil, member: member
            ))
        }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !needle.isEmpty {
            rows = rows.filter { $0.nick.lowercased().contains(needle) || $0.jid.contains(needle) }
        }
        var grouped: [MemberSection: [MemberRow]] = [:]
        for row in rows {
            let isIgnored = !row.isSelf && ignored.contains(jid: row.jid, nick: row.nick, occupantID: row.occupant?.occupantId ?? "")
            grouped[isIgnored ? .ignored : section(of: row), default: []].append(row)
        }
        return MemberSection.allCases.compactMap { section in
            guard let list = grouped[section], !list.isEmpty else { return nil }
            return (section, sortedByName(list))
        }
    }

    /// The rows by name, case and accents aside: each key worked out once,
    /// not twice per comparison (a 500-occupant room's page sorted for
    /// seconds); equal names by their rows' ids, so a redraw never
    /// shuffles them.
    static func sortedByName(_ rows: [MemberRow]) -> [MemberRow] {
        rows.map { (key: $0.displayName.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil), row: $0) }
            .sorted { $0.key != $1.key ? $0.key < $1.key : $0.row.id < $1.row.id }
            .map(\.row)
    }

    static func section(of row: MemberRow) -> MemberSection {
        if row.occupant == nil { return .offline }
        switch row.rank {
        case .owner: return .owners
        case .admin: return .admins
        case .moderator: return .moderators
        case .participant: return .participants
        case .visitor, .none: return .visitors
        }
    }

    // MARK: The chat list (§5.1)

    /// Whether the chat list draws a row (web's `state/chat-actions.ts`
    /// isListed, CHATLIST.md §2): never one the user closed; otherwise a
    /// conversation -- history either way, a draft, Saved messages, and for a
    /// room a join (or one on the way), autojoin or an invite waiting. A
    /// roster contact never written to, or a bookmark with none of those, is
    /// the address book's (the Contacts tab), not a conversation.
    static func isListed(_ entry: ChatEntry) -> Bool {
        guard !entry.jid.isEmpty, !entry.closed else { return false }
        if entry.lastActivity > 0 || entry.lastMessage != nil || entry.selfChat { return true }
        if !entry.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        guard entry.isRoom else { return false }
        return entry.autojoin || entry.invited || ["joined", "joining"].contains(entry.roomState)
    }

    // MARK: Notifications (§3.6)

    /// The three choices of the group's notification setting.
    enum NotificationMode: String, CaseIterable, Sendable {
        case all
        case mentions
        case none

        /// What the room's chat-list row says (`notify`, the mute's expiry
        /// applied): the level its bell, its menus and Group info all show.
        /// libtacky's word for a room nobody set is mentions only.
        init(entry: ChatEntry, now: Date = Date()) {
            if !entry.isMuted(at: now) {
                self = .all
            } else {
                self = entry.notify == "none" ? .none : .mentions
            }
        }
    }
}
