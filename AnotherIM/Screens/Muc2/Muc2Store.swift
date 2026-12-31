import Combine
import Foundation

/// MUC2 rooms for the app (libtacky's `muc2` module, HANDBOOK §muc2): the
/// services of each account's server, a room's facts, its channels and our
/// permissions there, and the verbs -- make a room or a channel, join or
/// leave it, make an invite link, read the card a link opens. Read when
/// first asked; the module's events keep it current. A channel's chat is
/// the muc module's, joined through the bookmarks as any room. One per app
/// (`AppEnvironment.muc2`): the chat list's grouping and the room page read
/// the same one. anotherim-js `state/muc2.ts`, method for method.
///
/// Written blind on 2026-11-23 (TACKY-MIGRATION.md §10).
@MainActor
final class Muc2Store: ObservableObject {
    /// What a join came to: in, filed for a moderator (a knock room), or
    /// refused with the room's words.
    enum JoinResult: Equatable {
        case joined(TackyTypes.MuxJoined)
        case knocked
        case refused(String)
    }

    /// an accepted invitation refused by its room, in the room's words
    struct RefusedInvite {
        let owner: BareJID
        let room: String
        let why: String
    }

    private struct Account {
        var services: [TackyTypes.MuxService]?
        var servicesAsking = false
        var servicesRetry = Date.distantPast
        var rooms: [String: TackyTypes.MuxRoom] = [:]
        var channels: [String: [TackyTypes.MuxChannel]] = [:]
        /// Our permissions by room or channel JID (lower case).
        var perms: [String: TackyTypes.MuxPermissions] = [:]
        var asking: Set<String> = []
        /// rooms that could not be read: a redraw does not ask again
        var unreadable: Set<String> = []
        /// Rooms whose join waits for a moderator.
        var knocked: Set<String> = []
        /// The last `<JoinRefused>` per room: its conditions.
        var refusals: [String: (condition: String, app: String)] = [:]
        /// rooms and channels whose invitation was accepted and not answered yet
        var accepted: Set<String> = []
        /// Rooms joined or left this session: true for in.
        var membership: [String: Bool] = [:]
        var permsRetry: [String: Date] = [:]
    }

    /// Bumped on every change, for the views that read through the methods.
    @Published private(set) var revision: UInt64 = 0

    /// no call of ours waits for that answer
    let refusedInvites = PassthroughSubject<RefusedInvite, Never>()

    private let runtime: XMPPRuntime?
    private var accounts: [BareJID: Account] = [:]
    private var eventsTask: Task<Void, Never>?
    /// The chat rows of the rooms' channels, by account (the chat list hands them over).
    private var rows: [BareJID: [ChatEntry]] = [:]

    private static let permsRetry: TimeInterval = 30

    init(runtime: XMPPRuntime?) {
        self.runtime = runtime
    }

    deinit {
        eventsTask?.cancel()
    }

    private var api: TackyAPI? { runtime?.api }

    private func changed() {
        revision &+= 1
    }

    // MARK: - Services

    /// The account's MUC2 services; nil until read (asked once, again a minute after a failure).
    func services(_ owner: BareJID) -> [TackyTypes.MuxService]? {
        startEventsIfNeeded()
        let account = accounts[owner] ?? Account()
        if account.services == nil, !account.servicesAsking, Date() >= account.servicesRetry {
            Task { await loadServices(owner) }
        }
        return account.services
    }

    /// The services where this account may make a room.
    func creatable(_ owner: BareJID) -> [TackyTypes.MuxService]? {
        services(owner)?.filter { $0.mayCreate != false }
    }

    private func loadServices(_ owner: BareJID) async {
        guard let api, accounts[owner]?.servicesAsking != true else { return }
        accounts[owner, default: Account()].servicesAsking = true
        do {
            accounts[owner, default: Account()].services = try await api.muc2Services(owner.rawValue)
        } catch {
            accounts[owner, default: Account()].servicesRetry = Date().addingTimeInterval(60)
        }
        accounts[owner, default: Account()].servicesAsking = false
        changed()
    }

    /// Whether `room` is a MUC2 room as far as the account knows: read as
    /// one already, or on one of its server's MUC2 services.
    func isKnownRoom(_ owner: BareJID, room: String) async -> Bool {
        let key = RoomAddress.room(room)
        if let known = accounts[owner]?.rooms[key], known.isRoom == true || known.tokenInvite == true { return true }
        if accounts[owner]?.services == nil { await loadServices(owner) }
        let domain = JIDText.domain(key)
        return !domain.isEmpty && (accounts[owner]?.services ?? []).contains { $0.jid.lowercased() == domain }
    }

    // MARK: - A room

    /// A room's facts and our standing there; nil until read.
    func room(_ owner: BareJID, _ room: String) -> TackyTypes.MuxRoom? {
        startEventsIfNeeded()
        let key = RoomAddress.room(room)
        let found = accounts[owner]?.rooms[key]
        if found == nil { readRoomOnce(owner, key) }
        return found
    }

    @discardableResult
    func refreshRoom(_ owner: BareJID, _ room: String) async -> TackyTypes.MuxRoom? {
        guard let api else { return nil }
        let key = RoomAddress.room(room)
        accounts[owner, default: Account()].asking.insert("r \(key)")
        if accounts[owner]?.unreadable.remove(key) != nil { changed() }
        defer {
            accounts[owner, default: Account()].asking.remove("r \(key)")
            changed()
        }
        guard var found = try? await api.muc2Room(owner.rawValue, jid: key) else {
            accounts[owner, default: Account()].unreadable.insert(key)
            return nil
        }
        if found.jid.isEmpty { found.jid = key }
        accounts[owner, default: Account()].rooms[key] = found
        return found
    }

    /// A room's channels in the room's order; nil until read.
    func channels(_ owner: BareJID, _ room: String) -> [TackyTypes.MuxChannel]? {
        startEventsIfNeeded()
        let key = RoomAddress.room(room)
        let found = accounts[owner]?.channels[key]
        if found == nil, accounts[owner]?.asking.contains("c \(key)") != true {
            Task { await refreshChannels(owner, key) }
        }
        return found.map(Muc2Rules.channelOrder)
    }

    func refreshChannels(_ owner: BareJID, _ room: String) async {
        guard let api else { return }
        let key = RoomAddress.room(room)
        accounts[owner, default: Account()].asking.insert("c \(key)")
        if let list = try? await api.muc2Channels(owner.rawValue, room: key) {
            accounts[owner, default: Account()].channels[key] = list
        } else if accounts[owner]?.channels[key] == nil {
            accounts[owner, default: Account()].channels[key] = []
        }
        accounts[owner, default: Account()].asking.remove("c \(key)")
        changed()
    }

    /// A channel as its room lists it.
    func channel(_ owner: BareJID, room: String, jid: String) -> TackyTypes.MuxChannel? {
        accounts[owner]?.channels[RoomAddress.room(room)]?.first { RoomAddress.room($0.jid) == RoomAddress.room(jid) }
    }

    /// Whether we are a member: joined or left this session, else the
    /// room's own word, else a channel of it bookmarked and joining (`member`).
    func isMember(_ owner: BareJID, _ room: String) -> Bool {
        let key = RoomAddress.room(room)
        if let known = accounts[owner]?.membership[key] { return known }
        if let told = accounts[owner]?.rooms[key]?.member { return told }
        return rowsOf(owner, key).contains { $0.autojoin || $0.roomState == "joined" || $0.roomState == "joining" }
    }

    /// Whether our join waits for a moderator.
    func isKnocked(_ owner: BareJID, _ room: String) -> Bool {
        accounts[owner]?.knocked.contains(RoomAddress.room(room)) ?? false
    }

    /// Our permissions in a room or a channel: from the join, an event, else asked once.
    func permissions(_ owner: BareJID, _ jid: String) -> TackyTypes.MuxPermissions? {
        let key = RoomAddress.room(jid)
        let account = accounts[owner] ?? Account()
        if let found = account.perms[key] { return found }
        if !account.asking.contains("p \(key)"), Date() >= account.permsRetry[key] ?? .distantPast, let api {
            accounts[owner, default: Account()].asking.insert("p \(key)")
            Task {
                if let found = try? await api.muc2Permissions(owner.rawValue, jid: key) {
                    accounts[owner, default: Account()].perms[key] = found
                } else {
                    // Not a verdict on membership: asked again later, or at the next connect.
                    accounts[owner, default: Account()].permsRetry[key] = Date().addingTimeInterval(Self.permsRetry)
                }
                accounts[owner, default: Account()].asking.remove("p \(key)")
                changed()
            }
        }
        return nil
    }

    /// Whether we hold `permission` there (or everything); nil while unknown.
    func can(_ owner: BareJID, _ jid: String, _ permission: String) -> Bool? {
        guard let held = permissions(owner, jid) else { return nil }
        return held.allow.contains(permission) || held.allow.contains("administrator")
    }

    /// What we may do in the room, from what is known now.
    func abilities(_ owner: BareJID, _ room: String) -> Muc2Abilities {
        let key = RoomAddress.room(room)
        return Muc2Abilities(
            allow: Set(permissions(owner, key)?.allow ?? []),
            isOwner: isOwner(owner, key),
            keepsDefaults: (self.room(owner, key)?.features ?? []).contains(Muc2Abilities.defaultsFeature)
        )
    }

    /// Whether we own the room: its word for our affiliation, else whether we hold everything.
    func isOwner(_ owner: BareJID, _ room: String) -> Bool {
        let key = RoomAddress.room(room)
        if let told = accounts[owner]?.rooms[key], told.member != nil { return told.affiliation == "owner" }
        return can(owner, key, "administrator") == true
    }

    // MARK: - The verbs

    /// Make a room; its JID, or throws with the service's words, `Muc2MadeOtherwise` when it was made, but not with
    /// the encryption asked for.
    func create(
        _ owner: BareJID, service: String, name: String, description: String,
        isPublic: Bool, joinModel: String, template: String, encryption: String? = nil
    ) async throws -> String {
        guard let api else { throw XMPPError.notRunning }
        var otherwise: Muc2MadeOtherwise?
        let created: TackyTypes.MuxCreated
        do {
            created = try await api.muc2Create(
                owner.rawValue, service: service, name: name, description: description,
                isPublic: isPublic, joinModel: joinModel, template: template, encryption: encryption
            )
        } catch {
            guard let made = Muc2Rules.madeOtherwise(error), !made.jid.isEmpty else { throw error }
            otherwise = .room(made.jid, encryption: made.encryption)
            created = TackyTypes.MuxCreated(channels: [], room: made.jid)
        }
        let room = RoomAddress.room(created.room)
        guard !room.isEmpty else { throw TackyError.badReply("no room") }
        accounts[owner, default: Account()].channels[room] = created.channels
        accounts[owner, default: Account()].membership[room] = true
        changed()
        await refreshRoom(owner, room)
        await refreshChannels(owner, room)
        // The creator is its owner and a member: its lobby joins as any room.
        await api.bookmarksJoin(owner.rawValue, jid: room)
        if let otherwise { throw otherwise }
        return room
    }

    /// Join a room (a token from a link, or none for an open room or a knock).
    func join(_ owner: BareJID, room: String, token: String = "", nick: String = "") async -> JoinResult {
        guard let api else { return .refused(XMPPError.notRunning.message) }
        let key = RoomAddress.room(room)
        do {
            let joined = try await api.muc2Join(owner.rawValue, room: key, token: token, nick: nick)
            // A knock room may answer with the filed request rather than an error.
            if joined.raw["knocked"].boolValue {
                accounts[owner, default: Account()].knocked.insert(key)
                changed()
                return .knocked
            }
            if let held = joined.permissions { accounts[owner, default: Account()].perms[key] = held }
            accounts[owner, default: Account()].knocked.remove(key)
            accounts[owner, default: Account()].membership[key] = true
            changed()
            await api.bookmarksJoin(owner.rawValue, jid: key, nick: joined.nick ?? nick)
            await refreshChannels(owner, key)
            // A channel the token was scoped to, joined too -- through its
            // bookmark, unless it has requirements.
            for sub in joined.subscriptions ?? [] where RoomAddress.room(sub.channel) != key && sub.level != "none" {
                if isRequiring(owner, room: key, channel: sub.channel) { continue }
                await api.bookmarksJoin(owner.rawValue, jid: RoomAddress.room(sub.channel))
            }
            return .joined(joined)
        } catch {
            let refused = accounts[owner]?.refusals.removeValue(forKey: key)
            if let refused, Muc2Rules.isKnock(condition: refused.condition, app: refused.app) {
                accounts[owner, default: Account()].knocked.insert(key)
                changed()
                return .knocked
            }
            return .refused(ErrorText.message(error))
        }
    }

    /// Leave the room: the membership ends, and every channel's chat with it. nil when done, else the words.
    func leave(_ owner: BareJID, room: String) async -> String? {
        guard let api else { return XMPPError.notRunning.message }
        let key = RoomAddress.room(room)
        // read before the leave takes them off the list
        let rows = rowsOf(owner, key)
        do {
            try await api.muc2Leave(owner.rawValue, room: key)
        } catch {
            return ErrorText.message(error)
        }
        accounts[owner, default: Account()].perms[key] = nil
        accounts[owner, default: Account()].membership[key] = false
        // `mux leave` leaves the lobby and the channels and removes their bookmarks itself (libtacky 1.5), on every
        // device of the account; a `bookmarks leave` after it would write each one back with autojoin off
        for row in rows {
            await api.chatClose(owner.rawValue, jid: RoomAddress.chat(row.bareJID))
        }
        changed()
        return nil
    }

    /// Destroy the room and all its channels (owners). nil when done, else the words.
    func destroy(_ owner: BareJID, room: String) async -> String? {
        guard let api else { return XMPPError.notRunning.message }
        let key = RoomAddress.room(room)
        do {
            try await api.muc2Destroy(owner.rawValue, room: key)
        } catch {
            return ErrorText.message(error)
        }
        accounts[owner, default: Account()].membership[key] = false
        for row in rowsOf(owner, key) {
            await RoomService(api: api, account: owner.rawValue, room: row.bareJID).remove(unsubscribe: false, clearHistory: false)
        }
        changed()
        return nil
    }

    /// A text channel's chat: joined through its bookmark first when it is not.
    func openChannel(_ owner: BareJID, channel: String) async {
        guard let api else { return }
        let key = RoomAddress.room(channel)
        let row = rows[owner]?.first { $0.bareJID.lowercased() == key }
        if row?.roomState != "joined" {
            await api.bookmarksJoin(owner.rawValue, jid: key)
        }
        await api.chatReopen(owner.rawValue, jid: RoomAddress.chat(key))
    }

    /// Whether a channel of `room` has requirements, as the room's channel list says.
    func isRequiring(_ owner: BareJID, room: String, channel: String) -> Bool {
        guard let found = self.channel(owner, room: room, jid: channel) else { return false }
        return !(found.requires ?? []).isEmpty
    }

    /// Make an invite link for the room (or one channel of it): `expire` seconds, `uses` (0 no limit),
    /// as an admin, with a label to know it by.
    func invite(
        _ owner: BareJID, room: String, channel: String = "", expire: Int = 0, uses: Int = 0, admin: Bool = false, label: String = ""
    ) async throws -> TackyTypes.MuxInvite {
        guard let api else { throw XMPPError.notRunning }
        return try await api.muc2Invite(
            owner.rawValue, room: RoomAddress.room(room), channel: channel, expire: expire, uses: uses, admin: admin, label: label
        )
    }

    /// The links made before that still admit someone: not revoked, not expired, not used up.
    func liveInvites(_ owner: BareJID, room: String, now: Date = Date()) async throws -> [TackyTypes.MuxInvite] {
        guard let api else { throw XMPPError.notRunning }
        let list = try await api.muc2Invites(owner.rawValue, room: RoomAddress.room(room))
        let stamp = Int64(now.timeIntervalSince1970 * 1_000_000)
        return list.filter { invite in
            guard let id = invite.id, !id.isEmpty, invite.revoked != true else { return false }
            if let expire = invite.expire, expire > 0, expire <= stamp { return false }
            return invite.usesLeft != 0
        }
    }

    func revokeInvite(_ owner: BareJID, room: String, id: String) async throws {
        guard let api else { throw XMPPError.notRunning }
        try await api.muc2RevokeInvite(owner.rawValue, room: RoomAddress.room(room), id: id)
    }

    /// What the room's service allows of an invite (mux-policy-0), nil while not known.
    func policy(_ owner: BareJID, room: String) -> TackyTypes.MuxPolicy? {
        let domain = JIDText.domain(RoomAddress.room(room)).lowercased()
        return services(owner)?.first { $0.jid.lowercased() == domain }?.policy
    }

    /// The card a link opens; throws with the room's words (an expired link, say).
    func preview(_ owner: BareJID, room: String, token: String) async throws -> TackyTypes.MuxPreview {
        guard let api else { throw XMPPError.notRunning }
        return try await api.muc2Preview(owner.rawValue, room: RoomAddress.room(room), token: token)
    }
}

// MARK: - A new channel

extension Muc2Store {
    /// Make a channel; its JID, or throws with the room's words, `Muc2MadeOtherwise` when it was made, but not as
    /// asked. Its address is made from its name. `isClear`: a text channel without encryption, for good.
    func createChannel(
        _ owner: BareJID, room: String, name: String, kind: String, category: String = "", isClear: Bool = false
    ) async throws -> String {
        guard let api else { throw XMPPError.notRunning }
        let slug = Muc2Rules.slug(of: name)
        do {
            let made = try await api.muc2CreateChannel(
                owner.rawValue, room: RoomAddress.room(room),
                slug: slug.isEmpty ? "c\(Int(Date().timeIntervalSince1970))" : slug,
                name: name, kind: kind, category: category, encryption: isClear ? "none" : nil
            )
            await refreshChannels(owner, room)
            return RoomAddress.room(made.channels.first?.jid ?? "")
        } catch {
            guard let made = Muc2Rules.madeOtherwise(error) else { throw error }
            await refreshChannels(owner, room)
            // the list may know what a channel that did not say is held as
            let listed = made.encryption == "unknown" ? channel(owner, room: room, jid: made.jid)?.encryption : nil
            throw Muc2MadeOtherwise.channel(encryption: listed ?? made.encryption)
        }
    }

    /// Whether a text channel of `room` may be made without encryption: its service says so.
    func makesClearChannels(_ owner: BareJID, room: String) async -> Bool {
        let service = JIDText.domain(RoomAddress.room(room))
        return (try? await api?.discoInfo(owner.rawValue, jid: service))?.features.contains(Muc2Rules.clearFeature) == true
    }
}

// MARK: - The chat list

extension Muc2Store {
    /// The chat list hands over its rows after each read, so a room knows its channels' rows.
    func setRows(_ entries: [ChatEntry], owner: BareJID) {
        let channels = entries.filter(\.isMuc2)
        guard rows[owner] != channels else { return }
        let known = Set((rows[owner] ?? []).filter(\.invited).map(\.jid))
        rows[owner] = channels
        // a room hidden from strangers can be read once it invites us
        let invited = channels.filter { $0.invited && !known.contains($0.jid) }.map { RoomAddress.room($0.muc2Room) }
        guard accounts[owner]?.unreadable.isDisjoint(with: invited) == false else { return }
        accounts[owner]?.unreadable.subtract(invited)
        changed()
    }

    /// The chat rows of a room's channels the list has.
    func rowsOf(_ owner: BareJID, _ room: String) -> [ChatEntry] {
        let key = RoomAddress.room(room)
        return (rows[owner] ?? []).filter { RoomAddress.room($0.muc2Room) == key }
    }

    /// A room's name: its facts', else its lobby row's, else its address.
    func roomName(_ owner: BareJID, _ room: String, rows given: [ChatEntry]? = nil) -> String {
        let key = RoomAddress.room(room)
        if let name = accounts[owner]?.rooms[key]?.name, !name.isEmpty { return name }
        let members = given ?? rowsOf(owner, key)
        // A channel's disco name is "Room · channel", the lobby's may be the room's alone.
        let lobby = members.first { $0.bareJID.lowercased() == key }
        let name = (lobby?.name).flatMap { $0.isEmpty ? nil : $0 } ?? members.first { $0.name.contains(" · ") }?.name ?? ""
        let head = name.components(separatedBy: " · ").first ?? name
        return head.isEmpty ? JIDText.localpart(key) : head
    }

    /// What the list's grouping asks (`Muc2Rules.group`), for one account.
    func groupingSource(_ owner: BareJID) -> Muc2Rules.GroupingSource {
        Muc2Rules.GroupingSource(
            name: { [weak self] room, members in self?.roomName(owner, room, rows: members.map(\.entry)) ?? room },
            muted: { $0.entry.isMuted() },
            channels: { [weak self] room in self?.accounts[owner]?.channels[room] }
        )
    }
}

// MARK: - Events

extension Muc2Store {
    nonisolated static func wants(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .muc2, .connectionState(.ready), .accountRemoved:
            return true

        default:
            return false
        }
    }

    private func startEventsIfNeeded() {
        guard eventsTask == nil, let runtime else { return }
        eventsTask = Task { @MainActor [weak self] in
            let events = await runtime.events(where: Muc2Store.wants)
            for await event in events {
                guard !Task.isCancelled, let self else { return }
                self.handle(event)
            }
        }
    }

    func handle(_ event: XMPPEvent) {
        guard let owner = event.account else { return }
        switch event.kind {
        case .muc2(let change):
            apply(change, owner: owner)

        case .connectionState(.ready):
            // A reconnect: what failed to be read is asked again at once.
            accounts[owner]?.permsRetry.removeAll()
            accounts[owner]?.unreadable.removeAll()
            accounts[owner]?.servicesRetry = .distantPast
            changed()

        case .accountRemoved:
            accounts[owner] = nil
            rows[owner] = nil
            changed()

        default:
            break
        }
    }

    func apply(_ change: Muc2Event, owner: BareJID) {
        if case .voiceMoved = change { return }
        // moved out, so changing it copies none of its tables
        var account = accounts.removeValue(forKey: owner) ?? Account()
        var reread: (room: Bool, channels: Bool) = (false, false)
        switch change {
        case .roomChanged(let room, let gone):
            account.unreadable.remove(room)
            if gone {
                account.rooms[room] = nil
                account.channels[room] = nil
                account.membership[room] = false
            } else {
                reread.room = account.rooms[room] != nil
            }

        case .channelsChanged(let room, _, _):
            reread.channels = account.channels[room] != nil

        case .permissionsChanged(_, let channel, let allow, let version, let until):
            account.perms[channel] = TackyTypes.MuxPermissions(allow: allow, until: until, version: version)
            account.permsRetry[channel] = nil

        case .joined(let room, _, _):
            account.knocked.remove(room)
            account.unreadable.remove(room)
            account.accepted = account.accepted.filter { !Muc2Rules.isJoined(through: room, invited: $0) }
            account.membership[room] = true
            reread.room = account.rooms[room] != nil

        case .left(let room):
            account.unreadable.remove(room)
            let channels = Set((account.channels[room] ?? []).map { RoomAddress.room($0.jid) })
            account.perms = account.perms.filter { $0.key != room && !channels.contains($0.key) }
            account.membership[room] = false
            reread.room = account.rooms[room] != nil

        case .joinRefused(let room, let condition, let app, let text):
            // Told before the join's error frame, so the join's catch finds it.
            account.refusals[room] = (condition, app)
            for invited in account.accepted where Muc2Rules.isJoined(through: room, invited: invited) {
                account.accepted.remove(invited)
                let why = text.isEmpty ? RoomJoinError(condition: condition, text: "").message : text
                refusedInvites.send(RefusedInvite(owner: owner, room: invited, why: why))
            }

        case .voiceMoved:
            break
        }
        accounts[owner] = account
        changed()
        if reread.room { Task { await refreshRoom(owner, change.room) } }
        if reread.channels { Task { await refreshChannels(owner, change.room) } }
    }
}

extension Muc2Store {
    /// asked from a draw: one request at a time, none after a failure
    private func readRoomOnce(_ owner: BareJID, _ key: String) {
        guard api != nil, accounts[owner]?.asking.contains("r \(key)") != true, !isUnreadable(owner, key) else { return }
        accounts[owner, default: Account()].asking.insert("r \(key)")
        Task { await refreshRoom(owner, key) }
    }

    /// the room could not be read; `refreshRoom` tries again
    func isUnreadable(_ owner: BareJID, _ room: String) -> Bool {
        let key = RoomAddress.room(room)
        return accounts[owner]?.rooms[key] == nil && accounts[owner]?.unreadable.contains(key) == true
    }

    /// join by a stored invitation; answered before the room is asked
    func acceptInvite(_ owner: BareJID, chat: String, id: String, room: String) async throws {
        guard let api else { throw XMPPError.notRunning }
        startEventsIfNeeded()
        let key = RoomAddress.room(room)
        accounts[owner, default: Account()].accepted.insert(key)
        do {
            try await api.mucAcceptInvite(owner.rawValue, chat: chat, id: id)
        } catch {
            accounts[owner]?.accepted.remove(key)
            throw error
        }
        Task { await RoomService(api: api, account: owner.rawValue, room: key).followAfterJoin(preferredNick: nil) }
    }
}
