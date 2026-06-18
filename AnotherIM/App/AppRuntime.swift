import another_logger_swift
import another_xmpp
import Foundation

// MARK: - Enums
enum AccountsAvailability: Equatable {
    case noAccounts
    case allDisabled
    case ready
}

struct ClientRuntimeEvent {
    let owner: BareJID
    let event: ClientEvent
}

enum ClientsRuntimeError: Error, Equatable {
    case clientNotFound(BareJID)
}

private struct ClientSession {
    let client: XMPPClientProto
    let eventTask: Task<Void, Never>
}

// MARK: - App runtime
final actor AppRuntime {
    private let store: AccountsStore
    private let applicationSupportURL: URL
    private let userAgent: UserAgent
    private let logger: LogSink

    private var accounts: [AccountRecord] = []
    private var sessions: [BareJID: ClientSession] = [:]

    init(
        store: AccountsStore,
        applicationSupportURL: URL,
        userAgent: UserAgent,
        logger: LogSink
    ) {
        self.store = store
        self.applicationSupportURL = applicationSupportURL
        self.userAgent = userAgent
        self.logger = logger
    }

    func start() async {}
    func stop() async {}

    var availability: AccountsAvailability {
        guard !accounts.isEmpty else { return .noAccounts }
        guard accounts.contains(where: \.enabled) else { return .allDisabled }
        return .ready
    }
}

// MARK: - Public start/stop
// extension AccountsRuntime {
//     func start() async throws -> AccountsAvailability {
//         do {
//             accounts = try await store.accounts()
//             for account in accounts where account.enabled {
//                 try await start(account)
//             }
//             return availability
//         } catch {
//             await stop()
//             throw error
//         }
//     }
//
//     func stop() async {
//         let sessions = Array(self.sessions.values)
//         for session in sessions {
//             session.eventsTask.cancel()
//         }
//         for session in sessions {
//             await session.hub.finish()
//         }
//         for session in sessions {
//             await session.client.dispatch(.disconnect)
//         }
//         self.sessions.removeAll()
//     }
// }
//
// // MARK: - Public selecting and events
// extension AccountsRuntime {
//     var availability: AccountsAvailability {
//         guard !accounts.isEmpty else { return .noAccounts }
//         guard accounts.contains(where: \.enabled) else { return .allDisabled }
//         return .ready
//     }
//
//     func activeClients() -> [(owner: BareJID, client: XMPPClientProto)] {
//         sessions
//             .map { owner, session in
//                 (owner: owner, client: session.client)
//             }
//             .sorted { left, right in
//                 left.owner.rawValue < right.owner.rawValue
//             }
//     }
//
//     func events(for owner: BareJID) async -> AsyncStream<ClientEvent>? {
//         await sessions[owner]?.hub.events()
//     }
// }
//
// // MARK: - Public, for registration and first login
// extension AccountsRuntime {
//     func saveAccountAndStartClient(
//         bareJid: BareJID,
//         password: String,
//         approvedCerts: [ApprovedCertificate]
//     ) async throws -> AccountsAvailability {
//         let account = try await store.saveAccount(bareJid: bareJid, password: password)
//         accounts.removeAll { storedAccount in
//             storedAccount.bareJid == account.bareJid
//         }
//         accounts.insert(account, at: 0)
//         try await start(account, certs: approvedCerts)
//         return availability
//     }
// }
//
// // MARK: - Internal
// private extension AccountsRuntime {
//     func start(_ account: AccountRecord, certs: [ApprovedCertificate] = []) async throws {
//         guard sessions[account.bareJid] == nil else { return }
//
//         let client = try makeClient(account)
//         let hub = ClientEventHub()
//         let task = makeEventTask(client: client, hub: hub, certs: certs)
//
//         sessions[account.bareJid] = ClientSession(client: client, hub: hub, eventsTask: task)
//         await client.dispatch(.connect)
//     }
//
//     func makeClient(_ account: AccountRecord) throws -> XMPPClientProto {
//         guard let localpart = account.bareJid.localpart else {
//             throw AuthFlowFailure.invalidAccountJid
//         }
//
//         let credentials = ClientCredentials(
//             username: localpart.rawValue,
//             password: account.password
//         )
//         let storageMaterial = try account.persistentStorageMaterial(
//             applicationSupportURL: applicationSupportURL
//         )
//         let config = XMPPClientConfig(
//             userAgent: userAgent,
//             storageType: .sqlCipher(storageMaterial),
//             bootstrapMode: .authenticate(credentials),
//             logger: logger.scoped("xmpp", nil)
//         )
//         return try makeXmppClient(
//             jid: account.bareJid.rawValue,
//             config: config
//         )
//     }
//
//     func makeEventTask(client: XMPPClientProto, hub: ClientEventHub, certs: [ApprovedCertificate]) -> Task<Void, Never> {
//         Task.detached {
//             let stream = await client.events
//             for await event in stream {
//                 guard !Task.isCancelled else { break }
//                 if
//                     case let .security(.certificateTrustApprovalRequested(challenge)) = event,
//                     certs.contains(where: { certificate in certificate.matches(challenge) })
//                 // swiftlint: disable:next opening_brace
//                 {
//                     await client.dispatch(
//                         .security(.approveTemporaryCertificate(challengeId: challenge.id))
//                     )
//                     continue
//                 }
//                 await hub.send(event)
//             }
//             await hub.finish()
//         }
//     }
// }
//
// // MARK: - Private client wrapper
// private final actor ClientEventHub {
//     private var continuations: [UUID: AsyncStream<ClientEvent>.Continuation] = [:]
//
//     func events() -> AsyncStream<ClientEvent> {
//         let subscriptionIdentifier = UUID()
//         let pair = AsyncStream<ClientEvent>.makeStream()
//
//         continuations[subscriptionIdentifier] = pair.continuation
//         pair.continuation.onTermination = { [weak self] _ in
//             Task {
//                 await self?.removeContinuation(subscriptionIdentifier: subscriptionIdentifier)
//             }
//         }
//
//         return pair.stream
//     }
//
//     func send(_ event: ClientEvent) {
//         for continuation in continuations.values {
//             continuation.yield(event)
//         }
//     }
//
//     func finish() {
//         for continuation in continuations.values {
//             continuation.finish()
//         }
//         continuations.removeAll()
//     }
//
//     private func removeContinuation(subscriptionIdentifier: UUID) {
//         continuations[subscriptionIdentifier] = nil
//     }
// }
