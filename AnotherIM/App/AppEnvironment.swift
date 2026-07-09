import another_logger_swift
import another_xmpp
import SwiftUI

// MARK: - Vault state
enum AccountsVaultState {
    case ready(AccountsVault)
    case failed(Error)

    var applicationSupportURL: URL {
        get throws {
            switch self {
            case .ready(let vault):
                return vault.applicationSupportURL

            case .failed(let error):
                throw error
            }
        }
    }
}

// MARK: - Environment
@MainActor
final class AppEnvironment: ObservableObject {
    @Published private(set) var rootState: RootState
    let clients = ClientsRuntime()
    let calls: CallsModel
    let notifications: AppNotificationModel
    let notificationWakeCoordinator = NotificationWakeCoordinator()

    private(set) var vault: AccountsVaultState
    private(set) var store: AccountsStore?
    private let userAgent: UserAgent
    private let logger: LogSink
    private var bootstrapTask: Task<Void, Never>?
    private var lifecycleRevision = 0

    private init() {
        userAgent = Self.makeUserAgent()
        logger = Self.makeLogger()
        calls = CallsModel(clients: clients)
        notifications = AppNotificationModel(clients: clients)

        do {
            vault = try .ready(AccountsVault.makeDefault())
            rootState = .loading
        } catch {
            vault = .failed(error)
            rootState = .failed(error.localizedDescription)
        }
    }

    static func makeDefault() -> AppEnvironment {
        AppEnvironment()
    }

    func bootstrap() async {
        if let bootstrapTask {
            await bootstrapTask.value
            return
        }

        guard rootState == .loading else {
            return
        }

        let task = Task { @MainActor in
            await self.refreshAppState()
        }
        bootstrapTask = task
        await task.value
        bootstrapTask = nil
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
            if vault.state() == .needsSetup {
                return .setupPin
            }

            guard let store else {
                return .locked
            }

            return try await makeRootState(store: store)
        }
    }

    private func makeRootState(store: AccountsStore) async throws -> RootState {
        let accounts = try await store.accounts()
        let availability = AccountsAvailability(accounts: accounts)

        switch availability {
        case .noAccounts:
            return .welcome(.noAccounts)

        case .allDisabled:
            return .welcome(.allDisabled)

        case .someEnabled:
            return .main
        }
    }
}

// MARK: - Pin setup
@MainActor
extension AppEnvironment {
    @discardableResult
    func setupPin(_ pin: String) async -> String? {
        guard case .ready(let vault) = vault else {
            await refreshAppState()
            return nil
        }

        do {
            let store = try await Task.detached(priority: .userInitiated) {
                try vault.setup(pin: pin)
            }.value

            self.store = store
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
        guard case .ready(let vault) = vault else {
            await refreshAppState()
            return nil
        }

        do {
            let store = try await Task.detached(priority: .userInitiated) {
                try vault.unlock(pin: pin)
            }.value

            self.store = store
            let ctx = try clientsContext()

            try await clients.startEnabledClients(from: store, ctx: ctx)
            calls.start()
            notifications.start()
            await syncPushRegistrations()
            await refreshAppState()
            return nil
        } catch {
            store = nil
            await clients.removeAllClients()
            rootState = .locked
            return error.localizedDescription
        }
    }

    func lock() async {
        calls.stop()
        notifications.stop()
        await clients.removeAllClients()
        store = nil
        await refreshAppState()
    }

    func recoverCallsAfterPushWake(ttlSeconds: Int = 30) async {
        let owners = await clients.activeOwners()
        for owner in owners {
            try? await clients.send(.init(
                owner: owner,
                action: .jingle(.wakeRecoveryStarted(ttlSeconds: ttlSeconds))
            ))
        }
    }
}

// MARK: - Env factory
@MainActor
extension AppEnvironment {
    func clientsContext() throws -> ClientsRuntimeContext {
        try ClientsRuntimeContext(
            applicationSupportURL: vault.applicationSupportURL,
            userAgent: userAgent,
            logger: logger
        )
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
                    "*.state"
                    // "app.xmpp.db.trace",
                    // "app.xmpp.omemo.db.trace"
                ],
                trim: [],
                untrim: [],
                enabledBackends: [.os]
            )
        #else
            let config = LoggerConfig(
                levelMap: ["*": .error],
                allow: [],
                deny: ["*"],
                trim: ["*"],
                untrim: [],
                enabledBackends: []
            )
        #endif

        return another_logger_swift.makeLogger(prefix: "app", config: config)
    }
}

// MARK: - App lifecycle
@MainActor
extension AppEnvironment {
    func handleScenePhase(_ phase: ScenePhase) async {
        switch phase {
        case .active:
            let revision = nextLifecycleRevision()
            await bootstrap()
            await resumeActiveClients(revision: revision)
            guard revision == lifecycleRevision else {
                return
            }
            await syncPushRegistrations()

        case .background:
            let revision = nextLifecycleRevision()
            await disconnectActiveClients(revision: revision)

        case .inactive:
            break

        @unknown default:
            break
        }
    }

    private func nextLifecycleRevision() -> Int {
        lifecycleRevision += 1
        return lifecycleRevision
    }

    private func resumeActiveClients(revision: Int) async {
        guard rootState == .main else {
            return
        }

        let owners = await clients.activeOwners()
        for owner in owners {
            guard revision == lifecycleRevision else {
                return
            }

            try? await clients.send(.init(
                owner: owner,
                action: .resume
            ))
        }
    }

    private func disconnectActiveClients(revision: Int) async {
        guard rootState == .main else {
            return
        }

        let owners = await clients.activeOwners()
        for owner in owners {
            guard revision == lifecycleRevision else {
                return
            }

            try? await clients.send(.init(
                owner: owner,
                action: .disconnect
            ))
        }
    }
}
