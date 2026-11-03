import AnotherModels
import Foundation

extension AccountsClient {
    /// The accounts in `AppEnvironment`, its runtime and the backend's API.
    /// Errors are rethrown as `XMPPError`, whose description is the backend's words.
    @MainActor
    static func live(_ env: AppEnvironment) -> AccountsClient {
        /// The record and the runtime for one account; `XMPPError` when gone.
        func record(_ jid: String) async throws -> AccountRecord? {
            try await env.reloadAccounts().first { $0.bareJID.rawValue == jid.lowercased() }
        }

        func api() throws -> TackyAPI { try env.api() }

        func wire<T>(_ work: () async throws -> T) async throws -> T {
            do { return try await work() } catch is CancellationError { throw CancellationError() } catch { throw XMPPError.from(error) }
        }

        func account(_ record: AccountRecord) async -> Account {
            let jid = record.bareJID
            let nick = (try? await api().nickGet(jid.rawValue, jid: jid.rawValue))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let name = nick.isEmpty ? (jid.localpart ?? jid.rawValue) : nick
            guard record.enabled, let runtime = try? env.xmppRuntime() else {
                return Account(jid: jid.rawValue, name: name, connection: .disabled)
            }
            return Account(jid: jid.rawValue, name: name, connection: Account.Connection(await runtime.state(for: jid)))
        }

        return AccountsClient(
            list: {
                try await wire {
                    var out: [Account] = []
                    for record in try await env.reloadAccounts() { out.append(await account(record)) }
                    return out
                }
            },
            changes: {
                AsyncStream { continuation in
                    let task = Task { @MainActor in
                        guard let runtime = try? env.xmppRuntime() else { return continuation.finish() }
                        for await event in await runtime.events() where event.kind.changesAnAccount {
                            continuation.yield()
                        }
                        continuation.finish()
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            },
            setEnabled: { jid, on in
                try await wire { try await env.setAccountEnabled(on, for: BareJID(jid)) }
            },
            details: { jid in
                try await wire {
                    guard let record = try await record(jid) else { return nil }
                    await env.avatars.request(record.bareJID, account: record.bareJID)
                    let status = record.enabled ? ((try? await api().oneStatus(jid)) ?? "") : ""
                    return AccountDetails(account: await account(record), enabled: record.enabled, status: status, websocketURL: record.websocketURL)
                }
            },
            setNickname: { jid, nick in try await wire { try await api().nickSet(jid, nick: nick) } },
            setStatus: { jid, status in try await wire { try await api().setOneStatus(jid, status.trimmingCharacters(in: .whitespacesAndNewlines)) } },
            setWebsocketURL: { jid, url in
                await (try? api())?.accountSet(jid, websocketURL: url)
                _ = try? await env.reloadAccounts()
            },
            setPassword: { jid, password, atServer in
                try await wire {
                    let bare = try BareJID(jid)
                    if atServer { try await api().accountChangePassword(jid, password: password) }
                    try await env.updateAccountPassword(password, for: bare)
                }
            },
            avatar: { jid in
                guard let bare = try? BareJID(jid) else { return nil }
                return env.avatars.imageData(for: bare, account: bare)
            },
            publishAvatar: { jid, data in try await wire { try await env.avatars.publish(data, account: BareJID(jid)) } },
            clearAvatar: { jid in try await wire { try await env.avatars.clearAvatar(account: BareJID(jid)) } },
            clearHistory: { jid in try await wire { try await api().messageClearHistory(jid) } },
            remove: { jid in
                try await wire { if let record = try await record(jid) { try await env.removeAccountLocally(record) } }
            },
            deleteFromServer: { jid in
                try await wire { if let record = try await record(jid) { try await env.unregisterAccount(record) } }
            },
            blocked: { jid in
                try await wire {
                    guard try await api().blockingSupported(jid) else { return nil }
                    return try await api().blockingList(jid)
                }
            },
            unblock: { jid, jids in
                try await wire {
                    if let jids { try await api().unblock(jid, jids: jids) } else { try await api().unblockAll(jid) }
                }
            },
            server: { jid in
                try await wire {
                    let bare = try BareJID(jid)
                    let api = try api()
                    let record = try await record(jid)
                    let endpoint = record.map { record in
                        !record.websocketURL.isEmpty ? record.websocketURL
                            : record.host.isEmpty ? "" : record.port > 0 ? "\(record.host):\(record.port)" : record.host
                    } ?? ""
                    let online = (try? await env.xmppRuntime().state(for: bare))?.permitsOnlineActions ?? false
                    let software = online ? try? await api.capsSoftwareVersion(jid, to: bare.domain) : nil
                    let push: ServerInfo.Push = switch (try? await api.pushSupported(jid)) ?? "unknown" {
                    case "supported": .supported
                    case "unsupported": .unsupported
                    default: .unknown
                    }
                    return ServerInfo(
                        domain: bare.domain,
                        software: software?.name ?? "",
                        version: software?.version ?? "",
                        os: software?.os ?? "",
                        endpoint: endpoint,
                        push: push,
                        identities: (try await api.capsServerIdentities(jid)).map { .init(category: $0.category, type: $0.type, name: $0.name) },
                        features: try await api.capsServerFeatures(jid)
                    )
                }
            },
            linkDevice: { jid in try await wire { try await api().backend.call(TackyWire.Account.linkDevice(acc: jid)).uri } },
            sessions: { jid in
                guard let api = try? api() else { return [] }
                if (try? await api.backend.call(TackyWire.Clients.supported(acc: jid))) == true,
                   let clients = try? await api.backend.call(TackyWire.Clients.list(acc: jid)) {
                    let iso = ISO8601DateFormatter()
                    return clients.map { client in
                        let name = [client.software ?? "", client.device ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                        return AccountSession(
                            id: client.id, name: name.isEmpty ? (client.sessions?.first?.resource ?? client.id) : name, connected: client.connected,
                            lastSeen: client.lastSeen.flatMap(iso.date(from:)), address: client.sessions?.first?.ip ?? client.lastIp ?? ""
                        )
                    }
                }
                let resources = (try? await api.backend.call(TackyWire.Presence.resources(acc: jid, jid: jid))) ?? [:]
                return resources.keys.sorted().map { AccountSession(id: $0, name: $0, connected: true) }
            },
            profile: { jid in try await wire { try await readProfile(api(), jid) } },
            saveProfile: { jid, profile in try await wire { try await writeProfile(api(), jid, profile) } }
        )
    }
}

extension Account.Connection {
    /// The runtime's view of a connection, in the new screens' words.
    init(_ state: XMPPConnectionState) {
        switch state {
        case .stopped, .suspended: self = .offline
        case .connecting, .authenticating: self = .connecting
        case .synchronizing: self = .synchronizing
        case .ready: self = .online
        case .reconnecting(_, let milliseconds): self = .reconnecting(retryIn: Double(milliseconds) / 1000)
        case .failed(let error): self = .failed(error.message)
        }
    }
}

/// Our vCard (`vcard get`, the merged vCard4 and vcard-temp) as the profile page edits it.
@MainActor
private func readProfile(_ api: TackyAPI, _ jid: String) async throws -> Profile {
    let card = try await api.backend.call(TackyWire.Vcard.get(acc: jid))
    var profile = Profile()
    profile.fullName = card.fn ?? ""
    profile.pronouns = card.pronouns ?? ""
    profile.about = card.desc ?? ""
    profile.emails = card.email ?? []
    profile.phones = card.tel ?? []
    profile.website = card.url ?? ""
    profile.organization = card.org ?? ""
    profile.title = card.title ?? ""
    profile.locality = card.locality ?? ""
    profile.country = card.country ?? ""
    profile.birthday = card.bday ?? ""
    profile.everyone = card.access == "public"
    return profile
}

/// `vcard set` with every field the page has: vCard4 to PEP and its vcard-temp copy; the rest of the card stays.
@MainActor
private func writeProfile(_ api: TackyAPI, _ jid: String, _ profile: Profile) async throws {
    _ = try await api.backend.call(TackyWire.Vcard.set(
        acc: jid, access: profile.everyone ? "public" : "contacts", bday: profile.birthday, country: profile.country,
        desc: profile.about, email: profile.emails, fn: profile.fullName, locality: profile.locality,
        org: profile.organization, pronouns: profile.pronouns, tel: profile.phones, title: profile.title, url: profile.website
    ))
}

private extension XMPPEventKind {
    /// An account came or went, or its connection or nickname changed.
    var changesAnAccount: Bool {
        switch self {
        case .accountAdded, .accountRemoved, .accountEnabled, .accountDisabled, .connectionState, .authError, .connError, .disconnected, .nickChanged:
            true

        default:
            false
        }
    }
}
