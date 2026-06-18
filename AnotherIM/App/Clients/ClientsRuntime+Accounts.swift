import another_logger_swift
import another_xmpp
import Foundation

// MARK: - Accounts availability
enum AccountsAvailability: Equatable {
    case noAccounts
    case allDisabled
    case someEnabled

    init(accounts: [AccountRecord]) {
        guard !accounts.isEmpty else {
            self = .noAccounts
            return
        }
        guard accounts.contains(where: \.enabled) else {
            self = .allDisabled
            return
        }
        self = .someEnabled
    }
}

// MARK: - Context
struct ClientsRuntimeContext {
    let applicationSupportURL: URL
    let userAgent: UserAgent
    let logger: LogSink
}

// MARK: - Accounts clients
extension ClientsRuntime {
    func startEnabledClients(from store: AccountsStore, ctx: ClientsRuntimeContext) async throws {
        let accounts = try await store.enabledAccounts()
        for account in accounts {
            let client = try makePersistentClient(account: account, ctx: ctx)
            try await appendClient(owner: account.bareJid, client: client)
        }
    }

    func saveAccountAndStartClient(bareJid: BareJID, password: String, store: AccountsStore, ctx: ClientsRuntimeContext) async throws {
        let account = try await store.saveAccount(bareJid: bareJid, password: password)
        let client = try makePersistentClient(account: account, ctx: ctx)
        try? await removeClient(owner: account.bareJid)
        try await appendClient(owner: account.bareJid, client: client)
    }
}

// MARK: - For bootstrap clients
extension ClientsRuntime {
    enum BootstrapMode {
        case authenticate
        case register
    }

    func makeLoginClient(bareJid: BareJID, password: String, ctx: ClientsRuntimeContext) throws -> XMPPClientProto {
        try makeInMemoryClient(bareJid: bareJid, password: password, mode: .authenticate, ctx: ctx)
    }

    func makeRegistrationClient(bareJid: BareJID, password: String, ctx: ClientsRuntimeContext) throws -> XMPPClientProto {
        try makeInMemoryClient(bareJid: bareJid, password: password, mode: .register, ctx: ctx)
    }
}

// MARK: - Persistent client factory
private extension ClientsRuntime {
    func makePersistentClient(account: AccountRecord, ctx: ClientsRuntimeContext) throws -> XMPPClientProto {
        guard let localpart = account.bareJid.localpart else {
            throw ClientsRuntimeError.invalidAccountJid(account.bareJid)
        }

        let credentials = ClientCredentials(
            username: localpart.rawValue,
            password: account.password
        )
        let storageMaterial = try account.persistentStorageMaterial(
            applicationSupportURL: ctx.applicationSupportURL
        )
        let config = XMPPClientConfig(
            userAgent: ctx.userAgent,
            storageType: .sqlCipher(storageMaterial),
            bootstrapMode: .authenticate(credentials),
            logger: ctx.logger.scoped("xmpp", nil)
        )

        return try makeXmppClient(
            jid: account.bareJid.rawValue,
            config: config
        )
    }

    func makeInMemoryClient(bareJid: BareJID, password: String, mode: BootstrapMode, ctx: ClientsRuntimeContext) throws -> XMPPClientProto {
        guard let localpart = bareJid.localpart else {
            throw ClientsRuntimeError.invalidAccountJid(bareJid)
        }
        let credentials = ClientCredentials(
            username: localpart.rawValue,
            password: password
        )

        let bootstrapMode: another_xmpp.BootstrapMode = switch mode {
        case .authenticate:
            .authenticate(credentials)

        case .register:
            .register(
                RegistrationRequest(username: localpart.rawValue, password: password)
            )
        }

        let config = XMPPClientConfig(
            userAgent: ctx.userAgent,
            storageType: .inMemory,
            bootstrapMode: bootstrapMode,
            logger: ctx.logger.scoped("xmpp-bootstrap", nil)
        )

        return try makeXmppClient(
            jid: bareJid.rawValue,
            config: config
        )
    }
}

// Will uncomment this a little bit later
// // MARK: - For new clients
// extension AppEnvironment {
//     func saveAccountAndStartClient(bareJid: BareJID, password: String) async throws {
//         guard let store else {
//             throw AccountsStoreError.missingAccountsStore
//         }
//
//         let applicationSupportURL = try vault.applicationSupportURL
//
//         try await clients.saveAccountAndStartClient(
//             bareJid: bareJid,
//             password: password,
//             store: store,
//             applicationSupportURL: applicationSupportURL,
//             userAgent: userAgent,
//             logger: logger
//         )
//
//         await refreshAppState()
//     }
// }
