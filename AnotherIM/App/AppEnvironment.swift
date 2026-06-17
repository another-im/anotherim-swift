import another_logger_swift
import another_xmpp
import SwiftUI

// MARK: - Services states enums
enum AccountsVaultState {
    case ready(AccountsVault)
    case failed(Error)
}

enum AccountsStoreState {
    case locked
    case unlocked(AccountsStore)
}

// MARK: - Environment
@MainActor
final class AppEnvironment: ObservableObject {
    @Published private(set) var rootState: RootState
    private(set) var vault: AccountsVaultState
    private(set) var accountsStore: AccountsStoreState

    private init() {
        do {
            vault = try .ready(AccountsVault.makeDefault())
            accountsStore = .locked
            rootState = .loading
        } catch {
            vault = .failed(error)
            accountsStore = .locked
            rootState = .failed(error.localizedDescription)
        }
    }

    static func makeDefault() -> AppEnvironment {
        AppEnvironment()
    }

    func bootstrap() async {
        guard rootState == .loading else { return }
        await refreshAppState()
    }
}

// MARK: - AppState changing
@MainActor
extension AppEnvironment {
    func refreshAppState() async {
        do {
            rootState = try await resolveRootState()
        } catch {
            rootState = .failed(error.localizedDescription)
        }
    }

    private func resolveRootState() async throws -> RootState {
        switch vault {
        case .failed(let error):
            return .failed(error.localizedDescription)

        case .ready(let vault):
            switch vault.state() {
            case .needsSetup:
                return .setupPin

            case .locked:
                return try await resolveExistingVaultState()
            }
        }
    }

    private func resolveExistingVaultState() async throws -> RootState {
        switch accountsStore {
        case .locked:
            return .locked

        case .unlocked(let store):
            return try await makeRootState(for: store)
        }
    }

    private func makeRootState(for store: AccountsStore) async throws -> RootState {
        let accounts = try await store.accounts()
        let enabledAccounts = accounts.filter(\.enabled)

        guard !accounts.isEmpty else {
            return .welcome(.noAccounts)
        }

        guard !enabledAccounts.isEmpty else {
            return .welcome(.allDisabled)
        }

        // TODO: clients should already be started by setup/unlock/login flow.
        // If we move startup here, rename refreshAppState() to refreshRuntimeAndAppState().
        return .main
    }
}

// MARK: - Pin setup
@MainActor
extension AppEnvironment {
    @discardableResult
    func setupPin(_ pin: String) async -> String? {
        guard case .ready(let readyVault) = vault else {
            await refreshAppState()
            return nil
        }

        do {
            let store = try await Task.detached(priority: .userInitiated) {
                try readyVault.setup(pin: pin)
            }.value
            accountsStore = .unlocked(store)

            // TODO: load accounts and start enabled clients here.
            // try await loadAccountsAndStartClients()

            await refreshAppState()
            return nil
        } catch {
            await refreshAppState()
            return error.localizedDescription
        }
    }
}

// MARK: Lock/Unlock
@MainActor
extension AppEnvironment {
    @discardableResult
    func unlock(pin: String) async -> String? {
        guard case .ready(let readyVault) = vault else {
            await refreshAppState()
            return nil
        }

        do {
            let store = try await Task.detached(priority: .userInitiated) {
                try readyVault.unlock(pin: pin)
            }.value
            accountsStore = .unlocked(store)

            // TODO: load accounts and start enabled clients here.
            // try await loadAccountsAndStartClients()

            // TODO: restore background reconnect after runtime split.
            // if pendingBackgroundWarmup {
            //     pendingBackgroundWarmup = false
            //     await reconnectEnabledClients()
            // }

            await refreshAppState()
            return nil
        } catch {
            accountsStore = .locked
            rootState = .locked
            return error.localizedDescription
        }
    }

    func lock() async {
        // TODO: stop account runtime here.
        // for task in eventTasks.values {
        //     task.cancel()
        // }
        //
        // for hub in eventHubs.values {
        //     await hub.finish()
        // }
        //
        // for client in clients.values {
        //     await client.dispatch(.disconnect)
        // }
        //
        // clients.removeAll()
        // eventHubs.removeAll()
        // eventTasks.removeAll()

        accountsStore = .locked
        await refreshAppState()
    }
}

//
// @MainActor
// final class AppServices: ObservableObject {
//     @Published private(set) var rootState: RootState = .loading
//     @Published private(set) var lastErrorText: String?
//
//     private let accountsVault: AccountsVault?
//     private let applicationSupportURL: URL?
//     private let logger: LogSink
//     private let startupError: Error?
//     private let userAgent: UserAgent
//
//     private var accountsStore: AccountsStore?
//     private var clients: [BareJID: XMPPClientProto] = [:]
//     private var eventHubs: [BareJID: ClientEventHub] = [:]
//     private var eventTasks: [BareJID: Task<Void, Never>] = [:]
//     private var pendingBackgroundWarmup = false
//
//     init(
//         accountsVault: AccountsVault,
//         applicationSupportURL: URL,
//         logger: LogSink,
//         userAgent: UserAgent
//     ) {
//         self.accountsVault = accountsVault
//         self.applicationSupportURL = applicationSupportURL
//         self.logger = logger
//         startupError = nil
//         self.userAgent = userAgent
//     }
//
//     init(startupError: Error, logger: LogSink, userAgent: UserAgent) {
//         accountsVault = nil
//         applicationSupportURL = nil
//         self.logger = logger
//         self.startupError = startupError
//         self.userAgent = userAgent
//     }
//
//     static func makeDefault() -> AppServices {
//         let logger = makeLogger()
//         let userAgent = makeUserAgent()
//
//         do {
//             let vault = try AccountsVault.makeDefault()
//             return AppServices(
//                 accountsVault: vault,
//                 applicationSupportURL: vault.applicationSupportURL,
//                 logger: logger,
//                 userAgent: userAgent
//             )
//         } catch {
//             return AppServices(
//                 startupError: error,
//                 logger: logger,
//                 userAgent: userAgent
//             )
//         }
//     }
//
//     func bootstrap() async {
//         guard rootState == .loading else {
//             return
//         }
//
//         if let startupError {
//             rootState = .failed(String(describing: startupError))
//             return
//         }
//
//         guard let accountsVault else {
//             rootState = .failed(String(describing: AccountsStoreError.invalidVaultState))
//             return
//         }
//
//         switch accountsVault.state() {
//         case .needsSetup:
//             rootState = .setupPin
//
//         case .locked:
//             rootState = .locked
//         }
//     }
//
//
//
//     func client(for bareJid: BareJID) -> XMPPClientProto? {
//         clients[bareJid]
//     }
//
//     func activeClients() -> [(owner: BareJID, client: XMPPClientProto)] {
//         clients
//             .map { owner, client in
//                 (owner: owner, client: client)
//             }
//             .sorted { left, right in
//                 left.owner < right.owner
//             }
//     }
//
//     func events(for bareJid: BareJID) async -> AsyncStream<ClientEvent>? {
//         await eventHubs[bareJid]?.events()
//     }
//
//     func handleBackgroundPushWarmup() async -> UIBackgroundFetchResult {
//         guard accountsStore != nil else {
//             pendingBackgroundWarmup = true
//             return .noData
//         }
//
//         await reconnectEnabledClients()
//         return .newData
//     }
//
//     func makeLoginClient(bareJid: BareJID, password: String) throws -> XMPPClientProto {
//         let credentials = try credentials(
//             bareJid: bareJid,
//             password: password
//         )
//         let config = XMPPClientConfig(
//             userAgent: userAgent,
//             storageType: .inMemory,
//             bootstrapMode: .authenticate(credentials),
//             logger: logger.scoped("xmpp-login", nil)
//         )
//
//         return try makeXmppClient(
//             jid: bareJid.rawValue,
//             config: config
//         )
//     }
//
//     func makeRegistrationClient(bareJid: BareJID, username: String, password: String) throws -> XMPPClientProto {
//         let request = RegistrationRequest(
//             username: username,
//             password: password
//         )
//         let config = XMPPClientConfig(
//             userAgent: userAgent,
//             storageType: .inMemory,
//             bootstrapMode: .register(request),
//             logger: logger.scoped("xmpp-registration", nil)
//         )
//
//         return try makeXmppClient(
//             jid: bareJid.rawValue,
//             config: config
//         )
//     }
//
//     func completeLogin(bareJid: BareJID, password: String, approvedCertificates: [ApprovedCertificate]) async throws {
//         guard let accountsStore else {
//             throw AccountsStoreError.missingAccountsStore
//         }
//
//         let account = try await accountsStore.saveAccount(
//             bareJid: bareJid,
//             password: password
//         )
//         try await startClient(
//             for: account,
//             approvedCertificates: approvedCertificates
//         )
//
//         lastErrorText = nil
//         rootState = .main
//     }
//
//     func completeRegistration(bareJid: BareJID, password: String, approvedCertificates: [ApprovedCertificate]) async throws {
//         try await completeLogin(
//             bareJid: bareJid,
//             password: password,
//             approvedCertificates: approvedCertificates
//         )
//     }
//
//     private func loadAccountsAndStartClients() async throws {
//         guard let accountsStore else {
//             throw AccountsStoreError.missingAccountsStore
//         }
//
//         let accounts = try await accountsStore.accounts()
//         let enabledAccounts = accounts.filter(\.enabled)
//
//         guard !accounts.isEmpty else {
//             lastErrorText = nil
//             rootState = .welcome(.noAccounts)
//             return
//         }
//
//         guard !enabledAccounts.isEmpty else {
//             lastErrorText = nil
//             rootState = .welcome(.allDisabled)
//             return
//         }
//
//         for account in enabledAccounts {
//             try await startClient(for: account)
//         }
//
//         lastErrorText = nil
//         rootState = .main
//     }
//
//     private func credentials(bareJid: BareJID, password: String) throws -> ClientCredentials {
//         guard let localpart = bareJid.localpart else {
//             throw AuthFlowFailure.invalidAccountJid
//         }
//
//         return ClientCredentials(
//             username: localpart.rawValue,
//             password: password
//         )
//     }
//
//     private func startClient(for account: AccountRecord, approvedCertificates: [ApprovedCertificate] = []) async throws {
//         guard clients[account.bareJid] == nil else {
//             return
//         }
//
//         guard let applicationSupportURL else {
//             throw AccountsStoreError.invalidVaultState
//         }
//
//         let credentials = try credentials(
//             bareJid: account.bareJid,
//             password: account.password
//         )
//         let userAgent = userAgent
//         let logger = logger.scoped("xmpp", nil)
//         let jid = account.bareJid.rawValue
//
//         let client = try await Task.detached(priority: .userInitiated) {
//             let storageMaterial = try account.persistentStorageMaterial(
//                 applicationSupportURL: applicationSupportURL
//             )
//             let config = XMPPClientConfig(
//                 userAgent: userAgent,
//                 storageType: .sqlCipher(storageMaterial),
//                 bootstrapMode: .authenticate(credentials),
//                 logger: logger
//             )
//
//             return try makeXmppClient(
//                 jid: jid,
//                 config: config
//             )
//         }.value
//
//         clients[account.bareJid] = client
//         startEventPump(
//             for: account.bareJid,
//             client: client,
//             approvedCertificates: approvedCertificates
//         )
//         await client.dispatch(.connect)
//     }
//
//     private func startEventPump(for bareJid: BareJID, client: XMPPClientProto, approvedCertificates: [ApprovedCertificate] = []) {
//         let hub = ClientEventHub()
//         eventHubs[bareJid] = hub
//
//         eventTasks[bareJid] = Task.detached {
//             let events = await client.events
//
//             for await event in events {
//                 if
//                     case let .security(.certificateTrustApprovalRequested(challenge)) = event,
//                     approvedCertificates.contains(where: { $0.matches(challenge) })
//                 {
//                     await client.dispatch(
//                         .security(.approveTemporaryCertificate(challengeId: challenge.id))
//                     )
//                     continue
//                 }
//
//                 await hub.yield(event)
//             }
//
//             await hub.finish()
//         }
//     }
//
//     private func reconnectEnabledClients() async {
//         for client in clients.values {
//             await client.dispatch(.connect)
//         }
//     }
//
//     private func fail(_ error: Error) {
//         lastErrorText = String(describing: error)
//         rootState = .failed(String(describing: error))
//     }
//
//     private static func makeUserAgent() -> UserAgent {
//         let defaults = UserDefaults.standard
//         let key = "anotherim.userAgent.uuid"
//         let uuid: String
//
//         if let storedUUID = defaults.string(forKey: key) {
//             uuid = storedUUID
//         } else {
//             uuid = UUID().uuidString
//             defaults.set(uuid, forKey: key)
//         }
//
//         return UserAgent(
//             uuid: uuid,
//             software: "another.im iOS",
//             device: UIDevice.current.model
//         )
//     }
//
//     private static func makeLogger() -> LogSink {
//         #if DEBUG
//             let config = LoggerConfig(
//                 levelMap: ["*": .debug],
//                 allow: [],
//                 deny: [
//                     "*state*"
//                     // "app.xmpp.db.trace",
//                     // "app.xmpp.omemo.db.trace"
//                 ],
//                 trim: [],
//                 untrim: [],
//                 enabledBackends: [.os]
//             )
//         #else
//             let config = LoggerConfig(
//                 levelMap: ["*": .error],
//                 allow: [],
//                 deny: ["*"],
//                 trim: ["*"],
//                 untrim: [],
//                 enabledBackends: []
//             )
//         #endif
//
//         return another_logger_swift.makeLogger(prefix: "app", config: config)
//     }
// }
