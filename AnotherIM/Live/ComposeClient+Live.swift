import AnotherModels
import Foundation

extension ComposeClient {
    /// New chat, Add contact, the groups and the requests over
    /// `AppEnvironment`'s runtime. Errors are rethrown as `XMPPError`, whose
    /// description is the backend's words; a group's own refusals keep theirs.
    @MainActor
    // swiftlint:disable:next function_body_length
    static func live(_ env: AppEnvironment) -> ComposeClient {
        func api() throws -> TackyAPI { try env.api() }

        func wire<T>(_ work: () async throws -> T) async throws -> T {
            do { return try await work() } catch is CancellationError { throw CancellationError() } catch { throw XMPPError.from(error) }
        }

        func enabled() async throws -> [AccountRecord] {
            try await env.reloadAccounts().filter(\.enabled)
        }

        // ponytail: one `presence get` per contact, in turn; a roster of
        // thousands wants the presences in one call or read as rows scroll in.
        func contacts(_ account: String) async throws -> [Contact] {
            try await wire {
                let api = try api()
                let blocked = Set((try? await api.blockingList(account)) ?? [])
                var out: [Contact] = []
                for item in try await api.rosterGet(account) where item.jid != account {
                    let best = try? await api.presenceGet(account, jid: item.jid)
                    let online = best?.isOnline == true
                    out.append(Contact(
                        jid: item.jid, name: item.name, subscription: Contact.subscription(item.subscription),
                        requested: item.ask == "subscribe", presence: online ? Presence(show: best?.show ?? "") : .offline,
                        status: online && best?.status.isEmpty == false ? best?.status : nil, blocked: blocked.contains(item.jid)
                    ))
                    out[out.count - 1].groups = item.groups
                }
                return out
            }
        }

        return ComposeClient(
            accounts: {
                try await wire {
                    let runtime = try? env.xmppRuntime()
                    var out: [Account] = []
                    for record in try await enabled() {
                        let jid = record.bareJID
                        let state = await runtime?.state(for: jid)
                        out.append(Account(jid: jid.rawValue, name: jid.localpart ?? jid.rawValue, connection: state.map { Account.Connection($0) } ?? .offline))
                    }
                    return out
                }
            },
            contacts: { account in try await contacts(account) },
            recipients: { account in
                try await wire {
                    let chats = try await api().chatList(account)
                        .filter { RoomPresentation.isListed($0) && !$0.invited }
                        .map { ChatSummary($0, account: account) }
                        .map { Recipient(id: $0.id, title: $0.title, isRoom: $0.isRoom) }
                    let known = Set(chats.map(\.id.jid))
                    let people = try await contacts(account).filter { !known.contains($0.jid) && !$0.blocked }.map {
                        Recipient(id: ChatID(account: account, jid: $0.jid), title: $0.name.isEmpty ? $0.jid : $0.name)
                    }
                    return chats + people.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                }
            },
            lookup: { account, jid in
                try await wire {
                    let api = try api()
                    // Their server answering is what an address can be checked by:
                    // a server tells nobody else whether an account exists.
                    let domain = jid.split(separator: "@").last.map(String.init) ?? jid
                    _ = try await api.discoInfo(account, jid: domain)
                    guard let card = try? await api.vcardFetch(account, jid: jid) else { return nil }
                    let name = [card.fullName, "\(card.given) \(card.family)", card.nickname]
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .first { !$0.isEmpty }
                    return name
                }
            },
            addContact: { account, jid, name in
                try await wire {
                    let runtime = try env.xmppRuntime()
                    guard await runtime.state(for: try BareJID(account)).permitsOnlineActions else { throw XMPPError.offline }
                    await runtime.api.rosterAdd(account, jid: jid, name: name.isEmpty ? nil : name)
                }
            },
            defaultNick: { account in
                (try? await api().bookmarksDefaultNick(account)) ?? ""
            },
            defaultService: { account in
                guard let runtime = try? env.xmppRuntime() else { return "" }
                let creator = RoomCreator(api: runtime.api, events: { await runtime.events() })
                return (try? await creator.findService(account: account)) ?? ""
            },
            roomPreview: { account, room in
                guard let info = try? await api().mucRoomInfo(account, jid: room), info.fetched else { return nil }
                return RoomPreview(
                    jid: info.jid.isEmpty ? room : info.jid, name: info.name ?? "", description: info.description ?? "",
                    occupants: info.occupants, passwordProtected: info.passwordProtected, membersOnly: info.membersOnly, archived: info.archived
                )
            },
            discoverRooms: { account, service in
                try await wire {
                    try await api().mucDiscoverRooms(account, service: service).map { ListedRoom(jid: $0.jid, name: $0.name, occupants: $0.occupants) }
                }
            },
            joinRoom: { account, room, nick, password in
                try await wire {
                    let api = try api()
                    await api.bookmarksJoin(account, jid: room, nick: nick, password: password ?? "")
                    await api.chatReopen(account, jid: RoomAddress.chat(room))
                    await RoomService(api: api, account: account, room: room).followAfterJoin(preferredNick: nick)
                }
            },
            createGroup: { group in
                let runtime: XMPPRuntime
                do { runtime = try env.xmppRuntime() } catch { throw XMPPError.from(error) }
                let request = RoomCreationRequest(
                    account: group.account,
                    preset: group.kind == .publicChannel ? .publicChannel : .privateGroup,
                    name: group.name,
                    description: group.description,
                    localpart: group.localpart,
                    nick: group.nick,
                    avatar: group.avatar,
                    invitees: group.members
                )
                let outcome: RoomCreationOutcome
                do {
                    outcome = try await RoomCreator(api: runtime.api, events: { await runtime.events() }).create(request)
                } catch let refusal as RoomCreationError {
                    throw refusal
                } catch {
                    throw XMPPError.from(error)
                }
                var notes = outcome.failedInvites.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" } + outcome.warnings
                if group.encrypted {
                    do {
                        try await runtime.api.omemoSetEnabledChecked(group.account, jid: outcome.room, enabled: true)
                    } catch {
                        notes.append(XMPPError.from(error).message)
                    }
                }
                return CreatedGroup(room: outcome.room, notes: notes)
            },
            requests: {
                guard let runtime = try? env.xmppRuntime(), let records = try? await enabled() else { return [] }
                var out: [ContactRequest] = []
                for record in records {
                    var asking = await runtime.subscriptionRequests(for: record.bareJID)
                    guard !asking.isEmpty else { continue }
                    // Approved elsewhere (another device): they see our presence now.
                    for item in (try? await runtime.api.rosterGet(record.bareJID.rawValue)) ?? [] where item.subscription == "from" || item.subscription == "both" {
                        guard let jid = try? BareJID(item.jid), asking.removeValue(forKey: jid) != nil else { continue }
                        await runtime.forgetSubscriptionRequest(jid, account: record.bareJID)
                    }
                    out += asking.map { ContactRequest(account: record.bareJID.rawValue, jid: $0.key.rawValue, nick: $0.value) }
                }
                return out.sorted { ($0.account, $0.jid) < ($1.account, $1.jid) }
            },
            requestChanges: {
                AsyncStream { continuation in
                    let task = Task { @MainActor in
                        guard let runtime = try? env.xmppRuntime() else { return continuation.finish() }
                        for await event in await runtime.events() {
                            switch event.kind {
                            case .rosterSubscribe, .rosterChanged, .accountEnabled, .accountDisabled, .accountRemoved: continuation.yield()
                            default: continue
                            }
                        }
                        continuation.finish()
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            },
            answer: { request, accept in
                guard let runtime = try? env.xmppRuntime(), let account = try? BareJID(request.account), let jid = try? BareJID(request.jid) else { return }
                if accept {
                    await runtime.api.rosterApprove(request.account, jid: request.jid)
                    await runtime.api.rosterAdd(request.account, jid: request.jid)
                } else {
                    await runtime.api.rosterDeny(request.account, jid: request.jid)
                }
                await runtime.forgetSubscriptionRequest(jid, account: account)
            },
            findPeople: { account, text in try await wire { try await searchDirectories(api(), account, text) } },
            resolve: { account, text in try await wire { try await resolveAddress(api(), account, text) } },
            invite: { account in try await wire { try await api().backend.call(TackyWire.Roster.invite(acc: account)) } },
            acceptInvite: { account, link in try await wire { try await api().backend.call(TackyWire.Roster.acceptInvite(acc: account, uri: link)) } }
        )
    }
}

/// Every people directory of the account's domain (a XEP-0055 service that is
/// no gateway) asked with the text, each person once.
@MainActor
private func searchDirectories(_ api: TackyAPI, _ account: String, _ text: String) async throws -> [PersonHit] {
    let services = try await api.backend.call(TackyWire.Search.services(acc: account))
    let directories = services.filter { service in
        (service.features ?? []).contains("jabber:iq:search")
            && !(service.identities ?? []).contains { $0["category"]?.stringValue == "gateway" }
    }
    guard !directories.isEmpty else { throw XMPPError(.notFound, String(localized: "Your server has no people directory.")) }
    var found: [PersonHit] = []
    var asked: Error?
    for service in directories {
        let jid = service.raw["jid"].stringValue
        guard !jid.isEmpty else { continue }
        do {
            let form = try await api.backend.call(TackyWire.Search.form(acc: account, service: jid))
            let answers = PeopleDirectory.answers(fields: form.fields.compactMap(\.var), text: text)
            guard !answers.isEmpty else { continue }
            let values = answers.mapValues { JSONValue.string($0.first ?? "") }
            let reply = try await api.backend.call(TackyWire.Search.submit(acc: account, service: jid, values: values, form: form.raw.objectValue))
            for row in reply.rows ?? [] {
                let person = row.raw["jid"].stringValue
                guard !person.isEmpty, !found.contains(where: { $0.jid == person }) else { continue }
                let fields = row.fields ?? [:]
                let name = ["fn", "FN", "name", "nick", "nickname"].lazy.compactMap { fields[$0] }.first { !$0.isEmpty }
                    ?? [fields["first"], fields["last"]].compactMap(\.self).joined(separator: " ")
                found.append(PersonHit(jid: person, name: name))
            }
        } catch {
            asked = error
        }
    }
    // Every directory refused: say so; some answered: what they found.
    if found.isEmpty, let asked { throw asked }
    return found
}

/// Text that is no XMPP address, through the domain's gateways (anotherim-js's
/// Add contact): a Matrix ID as mod_matrix_gw writes it, a Telegram @username
/// or id asked of the Telegram gateway once the account is linked to it,
/// anything else (a phone number) as `gateway resolve` reads it.
@MainActor
private func resolveAddress(_ api: TackyAPI, _ account: String, _ text: String) async throws -> ResolvedAddress {
    let gateways = try await listGateways(api, account)
    if let matrix = gateways.first(where: { $0.network == "matrix" }), let jid = ResolvedAddress.matrix(text, gateway: matrix.jid) {
        return ResolvedAddress(jid: jid, network: "Matrix")
    }
    if text.hasPrefix("@") || (!text.isEmpty && text.allSatisfy(\.isNumber) && text.count < 7) {
        guard let telegram = gateways.first(where: { $0.network == "telegram" }) else {
            throw XMPPError(.notFound, String(localized: "Your server has no gateway to Telegram."))
        }
        guard telegram.linked else {
            throw XMPPError(.notFound, String(localized: "Link your Telegram account in Other Networks to add someone by their username."))
        }
        let jid = try await api.backend.call(TackyWire.Gateway.translate(acc: account, address: text, jid: telegram.jid))
        return ResolvedAddress(jid: jid, network: "Telegram")
    }
    let found = try await api.backend.call(TackyWire.Gateway.resolve(acc: account, address: text))
    guard found.ok, !found.jid.isEmpty else {
        throw XMPPError(.notFound, found.error.isEmpty ? String(localized: "No network reaches that address.") : found.error)
    }
    let network = gateways.first { $0.jid == found.gateway }?.name ?? found.kind.capitalized
    return ResolvedAddress(jid: found.jid, network: network)
}
