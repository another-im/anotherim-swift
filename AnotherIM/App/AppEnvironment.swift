import another_logger_swift
import AnotherXMPPC
import os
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

    private(set) var vault: AccountsVaultState
    private(set) var store: AccountsStore?
    /// private let runtime: XMPPRuntime?
    /// private let runtimeCreationError: Error?
    /// private let logger: LogSink
    /// private let systemLogger = Logger(subsystem: "im.narayana.anotherim", category: "AppEnvironment")
    private var bootstrapTask: Task<Void, Never>?

    // private init(vault: AccountsVaultState, runtime: XMPPRuntime?, runtimeCreationError: Error?, rootState: RootState) {
    //     self.vault = vault
    //     self.runtime = runtime
    //     self.runtimeCreationError = runtimeCreationError
    //     self.rootState = rootState
    //     logger = Self.makeLogger()
    // }

    private init(vault: AccountsVaultState, rootState: RootState) {
        self.vault = vault
        self.rootState = rootState
    }

    static func makeDefault() -> AppEnvironment {
        do {
            return try AppEnvironment(
                vault: .ready(AccountsVault.makeDefault()),
                rootState: .loading
                // runtime: XMPPRuntime(),
                // runtimeCreationError: nil,
            )
        } catch {
            return AppEnvironment(
                vault: .failed(error),
                rootState: .failed(error.localizedDescription)
                // runtime: nil,
                // runtimeCreationError: error,
            )
        }
    }

    func bootstrap() async {
        if let bootstrapTask {
            await bootstrapTask.value
            return
        }
        guard rootState == .loading else { return }

        let task = Task { @MainActor in
            do {
                // guard let runtime else {
                //     throw runtimeCreationError ?? XMPPError.from(code: AXC_ERROR_INTERNAL)
                // }
                // try await runtime.start()
                await refreshAppState()
            } catch {
                rootState = .failed(error.localizedDescription)
            }
        }
        bootstrapTask = task
        await task.value
        bootstrapTask = nil
    }

    // func retryBootstrap() async {
    //     rootState = .loading
    //     await bootstrap()
    // }
    //
    // func xmppRuntime() throws -> XMPPRuntime {
    //     guard let runtime else {
    //         throw runtimeCreationError ?? XMPPError.from(code: AXC_ERROR_NOT_INITIALIZED)
    //     }
    //     return runtime
    // }
}

// MARK: - App state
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

            let accounts = try await store.accounts()
            let availability = AccountsAvailability(accounts: accounts)
            return availability == .someEnabled ? .main : .welcome(availability)
        }
    }
}

// MARK: - PIN
extension AppEnvironment {
    @discardableResult
    func setupPin(_ pin: String) async -> String? {
        guard case .ready(let vault) = vault else {
            await refreshAppState()
            return nil
        }

        do {
            store = try await Task.detached(priority: .userInitiated) {
                try vault.setup(pin: pin)
            }.value
            await refreshAppState()
            return nil
        } catch {
            await refreshAppState()
            return error.localizedDescription
        }
    }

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

            // let runtime = try xmppRuntime()
            let accounts = try await store.enabledAccounts()
            // for account in accounts {
            //     do {
            //         let clientID = try await runtime.addAccount(
            //             account,
            //             applicationSupportURL: vault.applicationSupportURL
            //         )
            //         _ = try await runtime.connect(clientID)
            //     } catch {
            //         systemLogger.error(
            //             "Account bootstrap failed jid=\(account.bareJID.rawValue, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
            //         )
            //     }
            // }

            await refreshAppState()
            return nil
        } catch {
            // if let runtime {
            //     await runtime.removeAllClients()
            // }
            store = nil
            rootState = .locked
            return error.localizedDescription
        }
    }

    func lock() async {
        // if let runtime {
        //     await runtime.removeAllClients()
        // }
        store = nil
        await refreshAppState()
    }
}

// // MARK: - Account cutover
// extension AppEnvironment {
//     func saveAndStartAccount(_ provisionalAccount: AccountRecord, provisionalClientID: XMPPClientID) async throws {
//         guard let store else {
//             throw AccountsStoreError.missingAccount(provisionalAccount.bareJID.rawValue)
//         }
//         let applicationSupportURL = try vault.applicationSupportURL
//         let runtime = try xmppRuntime()
//         let clientID = try await runtime.promoteClient(
//             provisionalClientID,
//             to: provisionalAccount,
//             applicationSupportURL: applicationSupportURL
//         )
//
//         do {
//             _ = try await store.saveAccount(provisionalAccount)
//             _ = try await runtime.connect(clientID)
//         } catch {
//             await runtime.removeClient(clientID)
//             try? await store.removeAccount(provisionalAccount.bareJID)
//             try? provisionalAccount.removeStorage(applicationSupportURL: applicationSupportURL)
//             throw error
//         }
//         await refreshAppState()
//     }
//
//     func discardProvisionalAccount(_ account: AccountRecord, clientID: XMPPClientID?) async {
//         if let clientID, let runtime {
//             await runtime.removeClient(clientID)
//         }
//         try? account.removeStorage(applicationSupportURL: vault.applicationSupportURL)
//     }
// }
//
// // MARK: - Account management
// extension AppEnvironment {
//     func accounts() async throws -> [AccountRecord] {
//         guard let store else { return [] }
//         return try await store.accounts()
//     }
//
//     func setAccountEnabled(_ enabled: Bool, for bareJID: BareJID) async throws {
//         guard let store else {
//             throw AccountsStoreError.missingAccount(bareJID.rawValue)
//         }
//         let runtime = try xmppRuntime()
//         let applicationSupportURL = try vault.applicationSupportURL
//
//         if enabled {
//             let account = try await store.setAccountEnabled(true, for: bareJID)
//             do {
//                 let clientID = try await runtime.addAccount(
//                     account,
//                     applicationSupportURL: applicationSupportURL
//                 )
//                 _ = try await runtime.connect(clientID)
//             } catch {
//                 await runtime.removeAccount(bareJID)
//                 _ = try? await store.setAccountEnabled(false, for: bareJID)
//                 throw error
//             }
//         } else {
//             _ = try await store.setAccountEnabled(false, for: bareJID)
//             await runtime.removeAccount(bareJID)
//         }
//
//         await refreshAppState()
//     }
//
//     func removeAccount(_ account: AccountRecord) async throws {
//         guard let store else {
//             throw AccountsStoreError.missingAccount(account.bareJID.rawValue)
//         }
//
//         if let runtime {
//             await runtime.removeAccount(account.bareJID)
//         }
//         try await store.removeAccount(account.bareJID)
//         try account.removeStorage(applicationSupportURL: vault.applicationSupportURL)
//         await refreshAppState()
//     }
// }
//
// // MARK: - Lifecycle
// extension AppEnvironment {
//     func handleScenePhase(_ phase: ScenePhase) async {
//         switch phase {
//         case .active:
//             await bootstrap()
//             if let runtime {
//                 _ = try? await runtime.networkChanged()
//                 await runtime.resumeAccounts()
//             }
//
//         case .background:
//             if let runtime {
//                 await runtime.suspendAccounts()
//             }
//
//         case .inactive:
//             break
//
//         @unknown default:
//             break
//         }
//     }
// }
//
// // MARK: - Logs
// extension AppEnvironment {
//     private static func makeLogger() -> LogSink {
//         #if DEBUG
//             let config = LoggerConfig(
//                 levelMap: ["*": .debug],
//                 allow: [],
//                 deny: [],
//                 trim: [],
//                 untrim: ["*"],
//                 enabledBackends: [.os, .file]
//             )
//         #else
//             let config = LoggerConfig(
//                 levelMap: ["*": .info],
//                 allow: [],
//                 deny: [],
//                 trim: ["*"],
//                 untrim: [],
//                 enabledBackends: [.file]
//             )
//         #endif
//         return another_logger_swift.makeLogger(prefix: "app", config: config)
//     }
//
//     func exportLogURL() async throws -> URL? {
//         try await logger.exportLogURL()
//     }
//
//     func clearLogs() async throws {
//         try await logger.clearLogs()
//     }
// }
