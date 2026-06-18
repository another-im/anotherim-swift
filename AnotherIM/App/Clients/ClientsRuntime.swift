import another_logger_swift
import another_xmpp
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

// MARK: - Clients runtime
final actor ClientsRuntime {
    private var subscribers: [UUID: AsyncStream<ClientRuntimeEvent>.Continuation] = [:]
    private var sessions: [BareJID: ClientRuntimeSession] = [:]

    init() {}

    func appendClient(owner: BareJID, client: another_xmpp.XMPPClientProto, connect: Bool = true) async throws {
        guard sessions[owner] == nil else {
            throw ClientsRuntimeError.clientAlreadyExists(owner)
        }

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

        session.eventPump.cancel()
        if disconnect {
            await session.client.dispatch(.disconnect)
        }
    }

    func removeAllClients(disconnect: Bool = true) async {
        let sessions = Array(sessions.values)
        self.sessions.removeAll()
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

    func send(_ action: ClientRuntimeAction) async throws {
        guard let session = sessions[action.owner] else {
            throw ClientsRuntimeError.clientNotFound(action.owner)
        }
        await session.client.dispatch(action.action)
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
                await self?.sendBroadcast(
                    ClientRuntimeEvent(owner: owner, event: event)
                )
            }
        }
    }
}
