import another_logger_swift
import another_xmpp
import Collections
import Foundation

// MARK: - Enums
struct ClientRuntimeEvent {
    let owner: BareJID
    let event: another_xmpp.ClientEvent
}

struct ClientRuntimeAction {
    let owner: BareJID
    let action: another_xmpp.ClientAction
}

private struct ClientRuntimeSession {
    let client: another_xmpp.XMPPClientProto
    let eventPump: Task<Void, Never>
}

private enum ClientRuntimeConnectionState {
    case offline
    case connecting
    case online
}

// MARK: - Clients runtime
final actor ClientsRuntime {
    private var subscribers: [UUID: AsyncStream<ClientRuntimeEvent>.Continuation] = [:]
    private var sessions: [BareJID: ClientRuntimeSession] = [:]
    private var connectionStates: [BareJID: ClientRuntimeConnectionState] = [:]
    private var tempCertsFingerprints: [BareJID: Set<String>] = [:]

    init() {}

    func appendClient(owner: BareJID, client: another_xmpp.XMPPClientProto, connect: Bool = true) async throws {
        guard sessions[owner] == nil else {
            throw ClientsRuntimeError.clientAlreadyExists(owner)
        }

        connectionStates[owner] = connect ? .connecting : .offline
        let eventPump = makeEventPump(owner: owner, client: client)
        sessions[owner] = ClientRuntimeSession(client: client, eventPump: eventPump)
        if connect {
            await client.dispatch(.connect)
        }
    }

    func removeClient(owner: BareJID, disconnect: Bool = true) async throws {
        guard let session = sessions.removeValue(forKey: owner) else {
            throw ClientsRuntimeError.clientNotFound(owner)
        }

        connectionStates[owner] = nil
        session.eventPump.cancel()
        if disconnect {
            await session.client.dispatch(.disconnect)
        }
    }

    func removeAllClients(disconnect: Bool = true) async {
        let sessions = Array(sessions.values)
        self.sessions.removeAll()
        connectionStates.removeAll()
        for session in sessions {
            session.eventPump.cancel()
            if disconnect {
                await session.client.dispatch(.disconnect)
            }
        }
    }

    func activeOwners() -> [BareJID] {
        sessions.keys.sorted { left, right in
            left.rawValue < right.rawValue
        }
    }

    func onlineOwners() -> [BareJID] {
        connectionStates
            .filter { _, state in state == .online }
            .map { owner, _ in owner }
            .sorted { left, right in
                left.rawValue < right.rawValue
            }
    }

    func isOnline(_ owner: BareJID) -> Bool {
        connectionStates[owner] == .online
    }

    func send(_ action: ClientRuntimeAction) async throws {
        guard let session = sessions[action.owner] else {
            throw ClientsRuntimeError.clientNotFound(action.owner)
        }
        await session.client.dispatch(action.action)
    }

    @discardableResult
    func sendIfOnline(_ action: ClientRuntimeAction) async throws -> Bool {
        guard connectionStates[action.owner] == .online else {
            return false
        }
        try await send(action)
        return true
    }

    func resumeOfflineClients() async {
        let sessions = sessions.filter { owner, _ in
            connectionStates[owner] == .offline
        }

        for (owner, session) in sessions {
            connectionStates[owner] = .connecting
            await session.client.dispatch(.resume)
        }
    }

    func trustCertificateFingerprints(_ fingerprints: Set<String>, for owner: BareJID) {
        guard !fingerprints.isEmpty else { return }
        tempCertsFingerprints[owner, default: []].formUnion(fingerprints)
    }
}

// MARK: - Clients runtime events
extension ClientsRuntime {
    func eventsStream() -> AsyncStream<ClientRuntimeEvent> {
        let (stream, continuation) = AsyncStream<ClientRuntimeEvent>.makeStream()
        let id = addSubscriber(continuation)
        continuation.onTermination = { @Sendable _ in
            Task { await self.removeSubscriber(id) }
        }
        return stream
    }

    private func addSubscriber(_ continuation: AsyncStream<ClientRuntimeEvent>.Continuation) -> UUID {
        let id = UUID()
        subscribers[id] = continuation
        return id
    }

    private func removeSubscriber(_ id: UUID) {
        subscribers[id] = nil
    }

    private func sendBroadcast(_ event: ClientRuntimeEvent) {
        for continuation in subscribers.values {
            continuation.yield(event)
        }
    }
}

// MARK: - Event pump
private extension ClientsRuntime {
    func makeEventPump(owner: BareJID, client: another_xmpp.XMPPClientProto) -> Task<Void, Never> {
        Task.detached { [weak self] in
            let stream = await client.events

            for await event in stream {
                guard !Task.isCancelled else { break }
                await self?.handleEvent(owner: owner, client: client, event: event)
            }
        }
    }

    func handleEvent(owner: BareJID, client: another_xmpp.XMPPClientProto, event: another_xmpp.ClientEvent) async {
        updateConnectionState(owner: owner, event: event)

        if
            case let .security(.certificateTrustApprovalRequested(challenge)) = event,
            tempCertsFingerprints[owner]?.contains(challenge.fingerprintSHA256) == true
        // swiftlint:disable:next opening_brace
        {
            await client.dispatch(.security(.approveTemporaryCertificate(challengeId: challenge.id)))
            return
        }

        sendBroadcast(ClientRuntimeEvent(owner: owner, event: event))
    }

    func updateConnectionState(owner: BareJID, event: another_xmpp.ClientEvent) {
        switch event {
        case .connection(.online):
            connectionStates[owner] = .online

        case .connection(.connecting),
             .connection(.connected),
             .connection(.authenticated):
            connectionStates[owner] = .connecting

        case .connection(.disconnected),
             .connection(.failed):
            connectionStates[owner] = .offline

        default:
            break
        }
    }
}

// MARK: Snapshots
extension ClientsRuntime {
    func rosterSnapshots() async -> OrderedDictionary<BareJID, [RosterItem]> {
        var snapshots: OrderedDictionary<BareJID, [RosterItem]> = [:]

        for (bareJid, session) in sessions {
            snapshots[bareJid] = (try? await session.client.rosterSnapshot().sorted()) ?? []
        }
        return snapshots
    }

    func chatsSnapshots() async -> OrderedDictionary<BareJID, [ChatSummary]> {
        var snapshots: OrderedDictionary<BareJID, [ChatSummary]> = [:]

        for (bareJid, session) in sessions {
            snapshots[bareJid] = (try? await session.client.chatSummariesSnapshot(limit: 999)) ?? []
        }
        return snapshots
    }

    func avatarSnapshots() async -> [BareJID: [BareJID: AvatarImage]] {
        var snapshots: [BareJID: [BareJID: AvatarImage]] = [:]

        for (bareJid, session) in sessions {
            snapshots[bareJid] = (try? await session.client.avatarSnapshot()) ?? [:]
        }

        return snapshots
    }
}
