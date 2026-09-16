import Foundation
import SwiftUI

struct SettingsAccountState: Equatable, Identifiable {
    let record: AccountRecord
    let connection: XMPPConnectionState
    let nickname: String?

    var id: BareJID {
        record.bareJID
    }
}

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published private(set) var accounts: [SettingsAccountState] = []
    @Published private(set) var workingAccounts: Set<BareJID> = []
    @Published private var enabledOverrides: [BareJID: Bool] = [:]
    @Published var errorMessage: String?

    private let appEnv: AppEnvironment
    private var eventsTask: Task<Void, Never>?
    private var reloadGeneration: UInt64 = 0

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    deinit {
        eventsTask?.cancel()
    }

    func activate() async {
        do {
            let runtime = try appEnv.xmppRuntime()
            await startEventsIfNeeded(runtime: runtime)
            await reloadAccounts(runtime: runtime)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func isEnabled(_ account: SettingsAccountState) -> Bool {
        enabledOverrides[account.id] ?? account.record.enabled
    }

    var isChangingAccount: Bool {
        !workingAccounts.isEmpty
    }

    func isLastEnabled(_ account: SettingsAccountState) -> Bool {
        guard isEnabled(account) else { return false }
        return accounts.filter(isEnabled).count == 1
    }

    func setEnabled(_ enabled: Bool, for bareJID: BareJID) async {
        guard workingAccounts.isEmpty else { return }
        workingAccounts.insert(bareJID)
        enabledOverrides[bareJID] = enabled

        defer {
            workingAccounts.remove(bareJID)
            enabledOverrides.removeValue(forKey: bareJID)
        }

        do {
            try await appEnv.setAccountEnabled(enabled, for: bareJID)
            if let runtime = try? appEnv.xmppRuntime() {
                await reloadAccounts(runtime: runtime)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private extension SettingsViewModel {
    func startEventsIfNeeded(runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        let events = await runtime.events()
        eventsTask = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled else { return }
                await self?.handle(event, runtime: runtime)
            }
            self?.eventsTask = nil
        }
    }

    func reloadAccounts(runtime: XMPPRuntime) async {
        reloadGeneration &+= 1
        let generation = reloadGeneration

        do {
            let records = try await appEnv.accounts().sorted {
                if $0.createdAt == $1.createdAt {
                    return $0.bareJID < $1.bareJID
                }
                return $0.createdAt < $1.createdAt
            }
            var values: [SettingsAccountState] = []
            values.reserveCapacity(records.count)

            for record in records {
                let connection = await runtime.state(for: record.bareJID)
                let existingNickname = accounts.first {
                    $0.id == record.bareJID
                }?.nickname
                let nickname: String?
                do {
                    nickname = try await runtime.nickSnapshot(
                        for: record.bareJID,
                        account: record.bareJID
                    )?.value
                } catch {
                    nickname = existingNickname
                }
                guard generation == reloadGeneration else { return }
                values.append(SettingsAccountState(
                    record: record,
                    connection: connection,
                    nickname: nickname
                ))
            }

            guard generation == reloadGeneration else { return }
            accounts = values
            let identifiers = Set(values.map(\.id))
            enabledOverrides = enabledOverrides.filter { identifiers.contains($0.key) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        guard let account = event.account else { return }
        guard let index = accounts.firstIndex(where: { $0.id == account }) else { return }

        if case .nickChanged(let snapshot) = event.kind, snapshot.jid == account {
            accounts[index] = SettingsAccountState(
                record: accounts[index].record,
                connection: accounts[index].connection,
                nickname: snapshot.value
            )
            return
        }

        guard event.kind.affectsConnectionState else { return }
        let connection = await runtime.state(for: account)
        accounts[index] = SettingsAccountState(
            record: accounts[index].record,
            connection: connection,
            nickname: accounts[index].nickname
        )
    }
}

extension XMPPEventKind {
    var affectsConnectionState: Bool {
        switch self {
        case .started,
             .stopped,
             .error,
             .disconnected,
             .tlsConnected,
             .saslSucceeded,
             .saslFailed,
             .bound,
             .sessionReady,
             .mamInitialReady,
             .initialSyncComplete,
             .messageSyncStarted,
             .messageSyncFinished,
             .messageSyncFailed,
             .lifecycleChanged:
            return true

        default:
            return false
        }
    }
}
