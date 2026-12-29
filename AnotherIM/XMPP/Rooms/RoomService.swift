import Foundation

/// The backend calls a group chat screen makes, in one place so the order
/// and the failure handling are tested over the fake transport rather than
/// left to the views (GROUPCHATS-SPEC.md §3).
struct RoomService: Sendable {
    let api: TackyAPI
    /// Our account's bare JID.
    let account: String
    /// The room's bare JID.
    let room: String

    init(api: TackyAPI, account: String, room: String) {
        self.api = api
        self.account = account.lowercased()
        self.room = RoomAddress.room(room)
    }

    var chat: String { RoomAddress.chat(room) }

    // MARK: Loading

    /// Everything the room screen reads when it opens. Each answer is
    /// optional: a room we are not in refuses some, a server without
    /// MUC/Sub or a group call answers errors, and the screen draws what came.
    func load() async -> RoomState {
        var state = RoomState(room: room, account: account)
        async let nick = try? api.mucMyNick(account, jid: room)
        async let role = try? api.mucMyRole(account, jid: room)
        async let affiliation = try? api.mucMyAffiliation(account, jid: room)
        async let occupantID = try? api.mucMyOccupantID(account, jid: room)
        async let info = try? api.mucRoomInfo(account, jid: room)
        async let subject = try? api.mucGetSubject(account, jid: room)
        async let occupants = try? api.mucOccupants(account, jid: room)
        async let omemo = try? api.omemoRoomStatus(account, jid: room)
        async let call = try? api.groupcallStatus(account, room: room)
        async let subscribed = try? api.mucsubSubscribed(account, jid: room)

        state.me = RoomSelf(nick: await nick ?? "", role: await role ?? "", affiliation: await affiliation ?? "", occupantID: await occupantID ?? "")
        if let info = await info, info.fetched { state.info = info }
        if let subject = await subject {
            state.subject = subject
            state.subjectKnown = true
        }
        for occupant in await occupants ?? [] where !occupant.nick.isEmpty {
            state.occupants[occupant.nick] = occupant
        }
        if state.me.isPresent { state.presence = .joined }
        state.omemoStatus = await omemo
        if let call = await call, call.active || call.joined {
            // A call held in the room itself; a hosted one is named by its events.
            state.call = RoomCallState(room: room, active: call.active, count: call.count, joined: call.joined)
        }
        if await subscribed == true {
            state.subscription = state.me.nick
        }
        return state
    }

    /// The member list (owners, admins, members); `nil` when the room shows none.
    func members() async -> [TackyTypes.MucMember]? {
        try? await api.mucMembers(account, jid: room)
    }

    /// The ban list; only admins may read it.
    func outcasts() async throws -> [RoomListItem] {
        try await api.mucGetList(account, jid: room, what: "outcast")
    }

    // MARK: Occupants

    /// Apply one action from the occupant card; `jid` is the target's bare JID
    /// where the action is on the affiliation (ban, membership, appointments).
    func perform(_ action: OccupantAction, nick: String, jid: String, reason: String? = nil) async throws {
        switch action.change {
        case nil:
            try await api.mucKick(account, jid: room, nick: nick, reason: reason)

        case (.role, let role)?:
            guard !nick.isEmpty else { throw RoomServiceError.notPresent }
            try await api.mucSetRole(account, jid: room, nick: nick, role: role, reason: reason)

        case (.affiliation, let affiliation)?:
            let target = jid.split(separator: "/", maxSplits: 1).first.map { String($0).lowercased() } ?? ""
            guard !target.isEmpty else { throw RoomServiceError.unknownJID }
            try await api.mucSetAffiliation(account, jid: room, target: target, affiliation: affiliation, nick: nick.isEmpty ? nil : nick, reason: reason)
        }
    }

    /// Lift a ban: the JID's affiliation goes back to none.
    func unban(_ jid: String) async throws {
        try await api.mucSetAffiliation(account, jid: room, target: jid.lowercased(), affiliation: "none")
    }

    /// Admit contacts to the room and tell them: in a members-only room each
    /// is made a member first, and one the room refuses is not invited (the
    /// invite would only bounce). Answers the refused ones with the room's words.
    func invite(_ jids: [String], membersOnly: Bool, reason: String? = nil) async -> [String: String] {
        var failed: [String: String] = [:]
        for jid in normalizedInvitees(jids) {
            if membersOnly {
                do {
                    try await api.mucSetAffiliation(account, jid: room, target: jid, affiliation: "member")
                } catch {
                    failed[jid] = XMPPError.from(error).message
                    continue
                }
            }
            await api.mucInvite(account, jid: room, to: jid, reason: reason)
        }
        return failed
    }

    func normalizedInvitees(_ jids: [String]) -> [String] {
        var seen = Set<String>()
        return jids.compactMap { raw in
            guard let jid = try? BareJID(raw).rawValue, jid != account, jid != room else { return nil }
            return seen.insert(jid).inserted ? jid : nil
        }
    }

    // MARK: Leaving

    /// Leave and hide the chat (web's "Leave and close"): the bookmark stays
    /// with autojoin off, the history stays, the MUC/Sub follow ends.
    func leave(unsubscribe: Bool) async {
        await api.bookmarksLeave(account, jid: room)
        await api.chatClose(account, jid: chat)
        if unsubscribe {
            try? await api.mucsubUnsubscribe(account, jid: room)
        }
    }

    /// Forget the group: the bookmark goes (leaving first), the follow ends.
    func remove(unsubscribe: Bool, clearHistory: Bool) async {
        await api.bookmarksRemove(account, jid: room)
        if unsubscribe {
            try? await api.mucsubUnsubscribe(account, jid: room)
        }
        if clearHistory {
            try? await api.messageClearHistory(account, chat: chat)
        }
    }

    /// Destroy the room for everyone (owner only), then forget it here.
    func destroy(reason: String?) async throws {
        try await api.mucDestroyRoom(account, jid: room, reason: reason)
        await api.bookmarksRemove(account, jid: room)
    }

    // MARK: Following on ejabberd (§3.6)

    /// After a join the user asked for (the join sheet, an accepted invite):
    /// follow the room where it speaks MUC/Sub, under the nick given, else
    /// the one we have there, else the bookmarks' default, else our localpart.
    @discardableResult
    func followAfterJoin(preferredNick: String?) async -> Bool {
        var nick = preferredNick?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if nick.isEmpty { nick = (try? await api.mucMyNick(account, jid: room)) ?? "" }
        if nick.isEmpty { nick = (try? await api.bookmarksDefaultNick(account)) ?? "" }
        if nick.isEmpty { nick = (try? BareJID(account))?.localpart ?? "" }
        return await subscribeIfSupported(nick: nick)
    }

    /// Subscribe where the room speaks MUC/Sub; whether we now follow it.
    @discardableResult
    func subscribeIfSupported(nick: String) async -> Bool {
        guard !nick.isEmpty, (try? await api.mucsubSupported(account, jid: room)) == true else { return false }
        do {
            try await api.mucsubSubscribe(account, jid: room, nick: nick)
            return true
        } catch {
            return false
        }
    }
}

enum RoomServiceError: Error, Equatable, LocalizedError {
    /// The occupant is not in the room, so a role cannot be set.
    case notPresent
    /// The room hides the occupant's JID, so an affiliation cannot be set.
    case unknownJID

    var errorDescription: String? {
        switch self {
        case .notPresent:
            return String(localized: "Rooms.error.notPresent", defaultValue: "They are not in the group now")

        case .unknownJID:
            return String(localized: "Rooms.error.unknownJID", defaultValue: "The group does not show their address")
        }
    }
}

// MARK: - Creating a room (§3.1)

struct RoomCreationRequest: Equatable, Sendable {
    var account: String
    var preset: RoomPreset
    var name: String
    var description = ""
    /// The channel's chosen localpart; `nil` for a private group (a random one).
    var localpart: String?
    /// The MUC service; `nil` to find the account's own.
    var service: String?
    var nick: String
    var password: String?
    var avatar: Data?
    var invitees: [String] = []
}

enum RoomCreationStep: Equatable, Sendable {
    case findingService
    case creating
    case configuring
    case saving
    case inviting(done: Int, total: Int)
}

struct RoomCreationOutcome: Equatable, Sendable {
    let room: String
    /// Invitees the room refused to admit, with its words.
    let failedInvites: [String: String]
    /// Answers the server's form had no field for (a preset it cannot fully honour).
    let skippedSettings: [String]
    /// What went wrong after the room existed (bookmark, avatar); the room is usable.
    let warnings: [String]
}

enum RoomCreationError: Error, Equatable, LocalizedError {
    case emptyName
    case invalidAddress
    case noService
    /// The address already names a room (someone else's, or one we made before).
    case addressTaken(String)
    case joinFailed(RoomJoinError)
    /// The owner form was refused; the half-made room was destroyed.
    case configFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyName:
            return String(localized: "Rooms.create.error.name", defaultValue: "Give the group a name")

        case .invalidAddress:
            return String(localized: "Rooms.create.error.address", defaultValue: "The address may not contain spaces or \" & ' / : < > @")

        case .noService:
            return String(localized: "Rooms.create.error.service", defaultValue: "Your server offers no group chat service")

        case .addressTaken(let room):
            return String(localized: "Rooms.create.error.taken", defaultValue: "\(room) is already taken")

        case .joinFailed(let reason):
            return reason.message

        case .configFailed(let text):
            return String(localized: "Rooms.create.error.config", defaultValue: "The server refused the group's settings: \(text)")
        }
    }
}

/// Makes a room on the current API (alpha3): find the service, join a new
/// address, wait for status 201, fill the owner form with the preset,
/// bookmark it, set the picture, admit and invite the people, follow it on
/// MUC/Sub. When libtacky offers `muc create`, `create` becomes one call.
struct RoomCreator: Sendable {
    let api: TackyAPI
    /// Every event from now on; subscribed before the join so the room's
    /// `RoomCreated` cannot slip past.
    let events: @Sendable () async -> AsyncStream<XMPPEvent>
    /// How long `RoomCreated` may lag the join's answer (both come off one
    /// presence, so it is next in line, not seconds away).
    var createdTimeout: Duration = .seconds(5)
    /// Fresh addresses a private group tries when its random one is taken.
    var attempts = 3

    func create(
        _ request: RoomCreationRequest,
        progress: @escaping @MainActor @Sendable (RoomCreationStep) -> Void = { _ in }
    ) async throws -> RoomCreationOutcome {
        let account = request.account.lowercased()
        let name = request.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw RoomCreationError.emptyName }
        if let localpart = request.localpart, !RoomAddress.isValidLocalpart(localpart) {
            throw RoomCreationError.invalidAddress
        }

        await progress(.findingService)
        let service: String
        if let given = request.service?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !given.isEmpty {
            service = given
        } else {
            service = try await findService(account: account)
        }

        await progress(.creating)
        let room = try await claimRoom(request, account: account, service: service)

        await progress(.configuring)
        let skipped = try await configure(room, request: request, name: name, account: account)

        await progress(.saving)
        var warnings: [String] = []
        do {
            try await api.bookmarksSave(account, jid: room, autojoin: true, name: name, nick: request.nick, password: request.password)
        } catch {
            warnings.append(XMPPError.from(error).message)
        }
        if let avatar = request.avatar {
            do {
                try await api.mucSetAvatar(account, jid: room, data: avatar)
            } catch {
                warnings.append(XMPPError.from(error).message)
            }
        }

        let roomService = RoomService(api: api, account: account, room: room)
        let invitees = roomService.normalizedInvitees(request.invitees)
        await progress(.inviting(done: 0, total: invitees.count))
        var failed: [String: String] = [:]
        for (index, jid) in invitees.enumerated() {
            failed.merge(await roomService.invite([jid], membersOnly: request.preset == .privateGroup)) { first, _ in first }
            await progress(.inviting(done: index + 1, total: invitees.count))
        }
        await roomService.subscribeIfSupported(nick: request.nick)
        return RoomCreationOutcome(room: room, failedInvites: failed, skippedSettings: skipped, warnings: warnings)
    }

    /// The account's MUC service: the first item of its domain with a
    /// `conference/text` identity; `conference.<domain>` when none says so
    /// (as web assumes), unless the domain lists nothing at all and errs.
    func findService(account: String) async throws -> String {
        let domain = (try? BareJID(account))?.domain ?? ""
        guard !domain.isEmpty else { throw RoomCreationError.noService }
        let items = (try? await api.discoItems(account, jid: domain)) ?? []
        for item in items where !item.jid.isEmpty {
            guard let info = try? await api.discoInfo(account, jid: item.jid) else { continue }
            let isText = info.identities.contains {
                ($0["category"] ?? .null).stringValue == "conference" && ($0["type"] ?? .null).stringValue == "text"
            }
            if isText { return item.jid.lowercased() }
        }
        return "conference.\(domain)"
    }

    private func claimRoom(_ request: RoomCreationRequest, account: String, service: String) async throws -> String {
        let fixed = request.localpart?.lowercased()
        let tries = fixed == nil ? max(1, attempts) : 1
        var lastTaken = ""
        for _ in 0 ..< tries {
            let room = "\(fixed ?? RoomAddress.randomLocalpart())@\(service)"
            guard (try? BareJID(room)) != nil else { throw RoomCreationError.invalidAddress }
            // A room we are in is taken; joining it again would reset it and the probe's leave would put us out.
            if (try? await api.mucIsJoined(account, jid: room)) == true {
                lastTaken = room
                continue
            }
            let stream = await events()
            do {
                // No history: should the address be someone's room, nothing of it is stored here.
                _ = try await api.mucJoin(account, jid: room, nick: request.nick, password: request.password, history: TackyTypes.MucHistory(maxstanzas: 0))
            } catch {
                let reason = RoomJoinError(XMPPError.from(error).message)
                switch reason {
                case .nickConflict, .membersOnly, .passwordRequired, .banned:
                    // Someone is already there: the address is not free.
                    lastTaken = room
                    continue

                default:
                    throw RoomCreationError.joinFailed(reason)
                }
            }
            if await waitForCreated(room, account: account, in: stream) {
                return room
            }
            await api.mucLeave(account, jid: room)
            lastTaken = room
        }
        throw RoomCreationError.addressTaken(lastTaken)
    }

    private func waitForCreated(_ room: String, account: String, in stream: AsyncStream<XMPPEvent>) async -> Bool {
        let timeout = createdTimeout
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await event in stream {
                    if case .room(.created(let created)) = event.kind, created == room,
                       event.account?.rawValue ?? account == account {
                        return true
                    }
                }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }

    private func configure(_ room: String, request: RoomCreationRequest, name: String, account: String) async throws -> [String] {
        do {
            let form = try await api.mucConfigGet(account, jid: room)
            let values = request.preset.values(name: name, description: request.description, password: request.password)
            let submission = RoomConfigForm.submission(from: form, values: values)
            // A private group the server cannot make members-only would be an open room: refuse it.
            if request.preset == .privateGroup, submission.skipped.contains("muc#roomconfig_membersonly") {
                throw RoomCreationError.configFailed(String(localized: "Rooms.create.error.membersOnly", defaultValue: "the server cannot make a members-only group"))
            }
            try await api.mucSetConfig(account, jid: room, form: submission.form)
            return submission.skipped
        } catch {
            try? await api.mucDestroyRoom(account, jid: room)
            if let creation = error as? RoomCreationError { throw creation }
            throw RoomCreationError.configFailed(XMPPError.from(error).message)
        }
    }
}
