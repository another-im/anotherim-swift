import AnotherModels
import Foundation
import Observation

/// A chat's details page: read when it opens and again on every change;
/// a write that fails says why once, in `error`.
@MainActor
@Observable
public final class ChatDetailsModel {
    /// Who sees whose status, as the page says it.
    public enum Sharing: Hashable, Sendable {
        case mutual, theyShare, weShare, asked, neither
    }

    /// The room's people of one rank, as the member list groups them.
    public struct MemberGroup: Identifiable, Hashable, Sendable {
        public var id: Occupant.Rank { rank }
        public let rank: Occupant.Rank
        public let members: [Occupant]
    }

    public let chat: ChatID
    public let client: ChatDetailsClient
    public private(set) var details: ChatDetails
    public private(set) var isLoaded = false
    public private(set) var isWorking = false
    /// The room was left for good: the page has nothing more to show.
    public private(set) var isGone = false
    public var error: String?
    /// The addresses the room refused, with its words, after an invitation.
    public var refused: [String: String] = [:]
    /// The member list's search, over nicks and addresses.
    public var memberQuery = ""

    /// `header`: what the conversation already knows, shown until the page is read.
    public init(chat: ChatID, client: ChatDetailsClient, header: ChatHeader) {
        self.chat = chat
        self.client = client
        details = ChatDetails(header: header)
    }

    public var header: ChatHeader { details.header }

    /// The room's people by rank, owners first, the ordinary and those
    /// without a rank together; ourselves first among our rank.
    public var members: [Occupant] {
        func rank(_ occupant: Occupant) -> Occupant.Rank { occupant.rank == .none ? .member : occupant.rank }
        return header.members.sorted { lhs, rhs in
            if rank(lhs) != rank(rhs) { return rank(lhs) < rank(rhs) }
            if lhs.isMe != rhs.isMe { return lhs.isMe }
            return lhs.nick.localizedCaseInsensitiveCompare(rhs.nick) == .orderedAscending
        }
    }

    /// `members` that match the search, by rank: owners, admins,
    /// moderators, members (and those without a rank), readers.
    public var memberGroups: [MemberGroup] {
        let shown = members.filter { matches(nick: $0.nick, jid: $0.jid) }
        let grouped = Dictionary(grouping: shown) { $0.rank == .none ? Occupant.Rank.member : $0.rank }
        return grouped.keys.sorted().map { MemberGroup(rank: $0, members: grouped[$0] ?? []) }
    }

    /// The member list's people who are not in the room now, as the search finds them.
    public var absentMembers: [AbsentMember] {
        (details.room?.absent ?? []).filter { matches(nick: $0.nick ?? "", jid: $0.jid) }
    }

    /// Everyone the room knows by address, here or not: no one to invite again.
    public var memberJIDs: [String] {
        header.members.compactMap(\.jid) + (details.room?.absent.map(\.jid) ?? [])
    }

    /// We own the room and no one else does: leaving would leave it unmanaged.
    public var isLastOwner: Bool {
        guard header.members.contains(where: { $0.isMe && $0.rank == .owner }) else { return false }
        let otherOwner = header.members.contains { !$0.isMe && $0.rank == .owner } || (details.room?.absent.contains { $0.rank == .owner } ?? false)
        return !otherOwner
    }

    private func matches(nick: String, jid: String?) -> Bool {
        let query = memberQuery.trimmingCharacters(in: .whitespaces)
        return query.isEmpty || nick.localizedStandardContains(query) || (jid?.localizedStandardContains(query) ?? false)
    }

    public var sharing: Sharing? {
        guard let contact = details.contact else { return nil }
        switch contact.subscription {
        case .mutual: return .mutual
        case .theyShare: return .theyShare
        case .weShare: return contact.requested ? .asked : .weShare
        case .none: return contact.requested ? .asked : .neither
        }
    }

    /// Neither seen nor asked: we may ask to see their status.
    public var canRequestSubscription: Bool {
        guard let contact = details.contact else { return false }
        return !contact.requested && contact.subscription != .mutual && contact.subscription != .theyShare
    }

    /// Our request to see them waits: we may withdraw it.
    public var canCancelRequest: Bool { details.contact?.requested == true }

    /// We let them see our status before they asked, and they have not: we may take that back.
    public var canRevokeApproval: Bool {
        guard let contact = details.contact else { return false }
        return contact.preApproved && !contact.asksUs && contact.subscription != .mutual && contact.subscription != .weShare
    }

    /// They see our status and did not just ask: we may stop that.
    public var canStopSharing: Bool {
        guard let contact = details.contact else { return false }
        return !contact.asksUs && (contact.subscription == .mutual || contact.subscription == .weShare)
    }

    /// The header's Audio and Video: a 1:1 with someone else who can be called and is not blocked.
    public var canCall: Bool {
        header.callable && canBeCalled
    }

    /// A contact one could call at all -- not a room, ourselves or someone
    /// blocked -- whether or not a call can be made now (`canCall`).
    public var canBeCalled: Bool {
        !header.isRoom && !header.isSelf && header.lock != .blocked
    }

    /// A room's Call: into its call going on, or a new one; not while we
    /// are out of the room or in its call already.
    public var canGroupCall: Bool {
        header.isRoom && header.lock == nil && header.roomCall?.joined != true
    }

    // MARK: Reading

    /// Read the page, then again on every change, while the page is up.
    public func follow() async {
        let changes = client.changes(chat)
        await reload()
        for await _ in changes {
            await reload()
        }
    }

    public func reload() async {
        details = await client.details(chat)
        isLoaded = true
    }

    // MARK: Writing

    public func rename(_ name: String) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != details.contact?.rosterName else { return }
        await run { try await $0.rename(self.chat, name) }
    }

    public func requestSubscription() async { await run { try await $0.requestSubscription(self.chat) } }
    public func setSharing(_ shared: Bool) async { await run { try await $0.setSharing(self.chat, shared) } }
    /// Their chat goes too, so the page does.
    public func removeContact() async {
        if await run({ try await $0.removeContact(self.chat) }) { isGone = true }
    }
    public func setBlocked(_ blocked: Bool) async { await run { try await $0.setBlocked(self.chat, blocked) } }
    public func reportSpam() async { await run { try await $0.reportSpam(self.chat) } }
    public func mute(_ duration: MuteDuration) async { await run { await $0.mute(self.chat, duration) } }
    public func setNotify(_ level: NotifyLevel) async { await run { await $0.setNotify(self.chat, level) } }
    public func cancelRequest() async { await run { try await $0.cancelRequest(self.chat) } }
    public func refreshAvatar() async { await client.refreshAvatar(chat) }
    public func groupCall(video: Bool) async {
        guard canGroupCall else { return }
        await run { try await $0.groupCall(self.chat, video) }
    }
    /// A refusal is said, and the switch shows what the server keeps.
    public func setEncrypted(_ on: Bool) async { await run { try await $0.setEncrypted(self.chat, on) } }
    /// The commands they offer (a bot's, a gateway's), read once the page opens.
    public private(set) var commands: [BotCommand] = []

    public func loadCommands() async {
        guard !header.isRoom, !header.isSelf else { return }
        commands = await client.commands(chat)
    }

    public func setEphemeral(_ seconds: Int) async { await run { try await $0.setEphemeral(self.chat, seconds) } }

    public func setSubject(_ subject: String) async {
        let subject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        guard subject != details.room?.subject else { return }
        await run { try await $0.setSubject(self.chat, subject) }
    }

    public func setNick(_ nick: String) async {
        let nick = nick.trimmingCharacters(in: .whitespacesAndNewlines)
        guard nick != details.room?.nick else { return }
        await run { try await $0.setNick(self.chat, nick) }
    }

    public func invite(_ jids: [String]) async {
        guard !jids.isEmpty else { return }
        await run { self.refused = await $0.invite(self.chat, jids) }
    }

    /// Leave the room; its chat leaves the list, so the page is gone too.
    public func leave() async {
        if await run({ await $0.leave(self.chat) }) { isGone = true }
    }

    public func removeRoom() async {
        if await run({ await $0.removeRoom(self.chat) }) { isGone = true }
    }

    // MARK: Running the room

    /// What we may do to someone present.
    public func actions(for occupant: Occupant) -> [MemberAction] {
        details.room?.actions[occupant.nick] ?? []
    }

    public func perform(_ action: MemberAction, nick: String, jid: String?, reason: String = "") async {
        let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        await run { try await $0.perform(self.chat, action, nick, jid ?? "", reason.isEmpty ? nil : reason) }
    }

    public func unban(_ jid: String) async { await run { try await $0.unban(self.chat, jid) } }
    public func setRoomAvatar(_ image: Data?) async { await run { try await $0.setRoomAvatar(self.chat, image) } }

    /// The settings form, or nil (and `error`) when the room would not give it.
    public func roomForm() async -> DataForm? {
        do {
            return try await client.roomForm(chat)
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    /// Whether the room took the settings.
    public func saveRoomForm(_ answers: [String: [String]]) async -> Bool {
        await run { try await $0.saveRoomForm(self.chat, answers) }
    }

    public func destroyRoom(reason: String) async {
        if await run({ try await $0.destroyRoom(self.chat, reason.trimmingCharacters(in: .whitespacesAndNewlines)) }) { isGone = true }
    }

    /// One write at a time; the page is read again after it, as not every
    /// backend tells of its own writes. Whether it went through.
    @discardableResult
    private func run(_ body: @escaping (ChatDetailsClient) async throws -> Void) async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        defer { isWorking = false }
        var done = true
        do {
            try await body(client)
        } catch is CancellationError {
            return false
        } catch {
            self.error = error.localizedDescription
            done = false
        }
        await reload()
        return done
    }
}
