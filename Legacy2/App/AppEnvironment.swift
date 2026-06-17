import another_logger_swift
import another_xmpp
import SwiftUI

// MARK: - Services states enums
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

enum AccountsRuntimeState {
    case locked
    case unlocked(AccountsRuntime)
}

// MARK: - Environment
@MainActor
final class AppEnvironment: ObservableObject {
    @Published private(set) var rootState: RootState
    let bootstrapClientFactory: BootstrapClientFactory

    private(set) var vault: AccountsVaultState
    private(set) var runtime: AccountsRuntimeState
    private let userAgent: UserAgent
    private let logger: LogSink

    private init() {
        userAgent = Self.makeUserAgent()
        logger = Self.makeLogger()
        bootstrapClientFactory = .init(
            userAgent: userAgent,
            logger: logger.scoped("bootstrap", nil)
        )

        do {
            let vault = try AccountsVault.makeDefault()
            self.vault = .ready(vault)
            runtime = .locked
            rootState = .loading
        } catch {
            vault = .failed(error)
            runtime = .locked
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
        switch runtime {
        case .locked:
            return .locked

        case .unlocked(let runtime):
            return try await makeRootState(for: runtime)
        }
    }

    private func makeRootState(for runtime: AccountsRuntime) async throws -> RootState {
        let availability = await runtime.availability
        switch availability {
        case .noAccounts:
            return .welcome(.noAccounts)

        case .allDisabled:
            return .welcome(.allDisabled)

        case .ready:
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

            let runtime = try makeRuntime(store: store)
            _ = try await runtime.start()
            self.runtime = .unlocked(runtime)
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

            let runtime = try makeRuntime(store: store)
            _ = try await runtime.start()
            self.runtime = .unlocked(runtime)
            await refreshAppState()
            return nil
        } catch {
            runtime = .locked
            rootState = .locked
            return error.localizedDescription
        }
    }

    func lock() async {
        if case .unlocked(let runtime) = runtime {
            await runtime.stop()
        }

        runtime = .locked
        await refreshAppState()
    }
}

// MARK: - Runtime factory
@MainActor
extension AppEnvironment {
    private func makeRuntime(store: AccountsStore) throws -> AccountsRuntime {
        let applicationSupportURL = try vault.applicationSupportURL
        return AccountsRuntime(
            store: store,
            applicationSupportURL: applicationSupportURL,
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
                    "*state*"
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
