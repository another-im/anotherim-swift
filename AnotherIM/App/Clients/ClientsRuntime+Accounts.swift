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
    func startEnabledClients(from store: AccountsStore, ctx: ClientsRuntimeContext, connect: Bool = true) async throws {
        let accounts = try await store.enabledAccounts()
        let owners = activeOwners()

        for account in accounts {
            guard !owners.contains(account.bareJid) else {
                continue
            }

            let client = try makePersistentClient(account: account, ctx: ctx)
            try await appendClient(owner: account.bareJid, client: client, connect: connect)
        }
    }

    func saveAccountAndStartClient(
        bareJid: BareJID,
        password: String,
        store: AccountsStore,
        ctx: ClientsRuntimeContext,
        trustedFingerprints: Set<String> = []
    ) async throws {
        let account = try await store.saveAccount(bareJid: bareJid, password: password)

        trustCertificateFingerprints(trustedFingerprints, for: account.bareJid)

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
