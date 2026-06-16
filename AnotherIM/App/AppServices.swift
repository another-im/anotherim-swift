import another_logger_swift
import another_xmpp
import SwiftUI
import UIKit

@MainActor
final class AppServices: ObservableObject {
    @Published private(set) var rootState: RootState = .loading
    @Published private(set) var selectedAccount: BareJID?
    @Published private(set) var lastErrorText: String?

    private let accountsVault: AccountsVault?
    private let applicationSupportURL: URL?
    private let logger: LogSink
    private let startupError: Error?
    private let userAgent: UserAgent

    private var accountsStore: AccountsStore?
    private var clients: [BareJID: XMPPClientProto] = [:]
    private var eventHubs: [BareJID: ClientEventHub] = [:]
    private var eventTasks: [BareJID: Task<Void, Never>] = [:]
    private var pendingBackgroundWarmup = false

    init(
        accountsVault: AccountsVault,
        applicationSupportURL: URL,
        logger: LogSink,
        userAgent: UserAgent
    ) {
        self.accountsVault = accountsVault
        self.applicationSupportURL = applicationSupportURL
        self.logger = logger
        startupError = nil
        self.userAgent = userAgent
    }

    init(startupError: Error, logger: LogSink, userAgent: UserAgent) {
        accountsVault = nil
        applicationSupportURL = nil
        self.logger = logger
        self.startupError = startupError
        self.userAgent = userAgent
    }

    static func makeDefault() -> AppServices {
        let logger = makeLogger()
        let userAgent = makeUserAgent()

        do {
            let vault = try AccountsVault.makeDefault()
            return AppServices(
                accountsVault: vault,
                applicationSupportURL: vault.applicationSupportURL,
                logger: logger,
                userAgent: userAgent
            )
        } catch {
            return AppServices(
                startupError: error,
                logger: logger,
                userAgent: userAgent
            )
        }
    }

    func bootstrap() async {
        guard rootState == .loading else {
            return
        }

        if let startupError {
            rootState = .failed(String(describing: startupError))
            return
        }

        guard let accountsVault else {
            rootState = .failed(String(describing: AccountsStoreError.invalidVaultState))
            return
        }

        switch accountsVault.state() {
        case .needsSetup:
            rootState = .setupPin

        case .locked:
            rootState = .locked
        }
    }

    func setupPin(_ pin: String, confirmation: String) async {
        lastErrorText = nil

        do {
            guard let accountsVault else {
                throw AccountsStoreError.invalidVaultState
            }

            let store = try accountsVault.setup(pin: pin, confirmation: confirmation)
            accountsStore = store
            try await loadAccountsAndStartClients()
        } catch AccountsStoreError.invalidPinConfirmation {
            lastErrorText = String(describing: AccountsStoreError.invalidPinConfirmation)
            rootState = .setupPin
        } catch {
            fail(error)
        }
    }

    func unlock(pin: String) async {
        lastErrorText = nil

        do {
            guard let accountsVault else {
                throw AccountsStoreError.invalidVaultState
            }

            let store = try accountsVault.unlock(pin: pin)
            accountsStore = store
            try await loadAccountsAndStartClients()

            if pendingBackgroundWarmup {
                pendingBackgroundWarmup = false
                await reconnectEnabledClients()
            }
        } catch AccountsStoreError.invalidPin {
            lastErrorText = String(describing: AccountsStoreError.invalidPin)
            rootState = .locked
        } catch {
            fail(error)
        }
    }

    func lock() async {
        for task in eventTasks.values {
            task.cancel()
        }
        for hub in eventHubs.values {
            await hub.finish()
        }

        for client in clients.values {
            await client.dispatch(.disconnect)
        }

        accountsStore = nil
        clients.removeAll()
        eventHubs.removeAll()
        eventTasks.removeAll()
        selectedAccount = nil
        rootState = .locked
    }

    func client(for bareJid: BareJID) -> XMPPClientProto? {
        clients[bareJid]
    }

    func events(for bareJid: BareJID) async -> AsyncStream<ClientEvent>? {
        await eventHubs[bareJid]?.events()
    }

    func handleBackgroundPushWarmup() async -> UIBackgroundFetchResult {
        guard accountsStore != nil else {
            pendingBackgroundWarmup = true
            return .noData
        }

        await reconnectEnabledClients()
        return .newData
    }

    private func loadAccountsAndStartClients() async throws {
        guard let accountsStore else {
            throw AccountsStoreError.missingAccountsStore
        }

        let accounts = try await accountsStore.enabledAccounts()

        guard !accounts.isEmpty else {
            lastErrorText = nil
            selectedAccount = nil
            rootState = .welcome
            return
        }

        for account in accounts {
            try await startClient(for: account)
        }

        lastErrorText = nil
        selectedAccount = accounts.first(where: \.selected)?.bareJid ?? accounts.first?.bareJid
        rootState = .main
    }

    private func startClient(for account: AccountRecord) async throws {
        guard clients[account.bareJid] == nil else {
            return
        }

        guard let applicationSupportURL else {
            throw AccountsStoreError.invalidVaultState
        }

        let storageMaterial = try account.persistentStorageMaterial(
            applicationSupportURL: applicationSupportURL
        )

        let credentials = ClientCredentials(
            username: account.bareJid.rawValue,
            password: account.password
        )
        let config = XMPPClientConfig(
            userAgent: userAgent,
            storageType: .sqlCipher(storageMaterial),
            bootstrapMode: .authenticate(credentials),
            logger: logger.scoped("xmpp", nil)
        )
        let client = try makeXmppClient(
            jid: account.bareJid.rawValue,
            config: config
        )

        clients[account.bareJid] = client
        startEventPump(for: account.bareJid, client: client)
        await client.dispatch(.connect)
    }

    private func startEventPump(for bareJid: BareJID, client: XMPPClientProto) {
        let hub = ClientEventHub()
        eventHubs[bareJid] = hub

        eventTasks[bareJid] = Task {
            let events = await client.events

            for await event in events {
                await hub.yield(event)
            }

            await hub.finish()
        }
    }

    private func reconnectEnabledClients() async {
        for client in clients.values {
            await client.dispatch(.connect)
        }
    }

    private func fail(_ error: Error) {
        lastErrorText = String(describing: error)
        rootState = .failed(String(describing: error))
    }

    private static func makeUserAgent() -> UserAgent {
        let defaults = UserDefaults.standard
        let key = "anotherim.userAgent.uuid"
        let uuid: String

        if let storedUUID = defaults.string(forKey: key) {
            uuid = storedUUID
        } else {
            uuid = UUID().uuidString
            defaults.set(uuid, forKey: key)
        }

        return UserAgent(
            uuid: uuid,
            software: "another.im iOS",
            device: UIDevice.current.model
        )
    }

    private static func makeLogger() -> LogSink {
        #if DEBUG
            let config = LoggerConfig(
                levelMap: ["*": .debug],
                allow: [],
                deny: [
                    // "app.xmpp.db.trace",
                    // "app.xmpp.omemo.db.trace"
                ],
                trim: ["*"],
                untrim: [],
                enabledBackends: [.os]
            )
        #else
            let config = LoggerConfig(
                levelMap: ["*": .debug],
                allow: [],
                deny: [
                    // "app.xmpp.db.trace",
                    // "app.xmpp.omemo.db.trace"
                ],
                trim: ["*"],
                untrim: [],
                enabledBackends: []
            )
        #endif

        return another_logger_swift.makeLogger(prefix: "app", config: config)
    }
}
