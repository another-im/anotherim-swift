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

/// The accounts list of the Settings tab: every configured account with its
/// `conn State` and its published nick (porting guide A8).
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
        } catch is CancellationError {
            // A cancelled task (a restarted `.task`) is not the person's error.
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
        } catch is CancellationError {
            // A cancelled task (a restarted `.task`) is not the person's error.
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private extension SettingsViewModel {
    func startEventsIfNeeded(runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        // Only what `handle` reads, picked before the main actor is woken.
        let events = await runtime.events { event in
            if case .nickChanged = event.kind { return true }
            return event.kind.affectsConnectionState
        }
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
            // `AppEnvironment.reloadAccounts` sorts by JID; the backend keeps no creation order.
            let records = try await appEnv.reloadAccounts()
            var values: [SettingsAccountState] = []
            values.reserveCapacity(records.count)

            for record in records {
                let connection = await runtime.state(for: record.bareJID)
                let existingNickname = accounts.first {
                    $0.id == record.bareJID
                }?.nickname
                let nickname = await Self.nickname(of: record.bareJID, runtime: runtime) ?? existingNickname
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
        } catch is CancellationError {
            // A cancelled task (a restarted `.task`) is not the person's error.
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// `nick get {acc, jid: acc}`: the account's own published nick, or nil when none or unreachable.
    static func nickname(of account: BareJID, runtime: XMPPRuntime) async -> String? {
        guard let nick = try? await runtime.api.nickGet(account.rawValue, jid: account.rawValue) else { return nil }
        let trimmed = nick.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        guard let account = event.account else { return }
        guard let index = accounts.firstIndex(where: { $0.id == account }) else { return }

        if case .nickChanged(let jid) = event.kind {
            guard jid.caseInsensitiveCompare(account.rawValue) == .orderedSame else { return }
            let nickname = await Self.nickname(of: account, runtime: runtime)
            guard let current = accounts.firstIndex(where: { $0.id == account }) else { return }
            accounts[current] = SettingsAccountState(
                record: accounts[current].record,
                connection: accounts[current].connection,
                nickname: nickname
            )
            return
        }

        guard event.kind.affectsConnectionState else { return }
        let connection = await runtime.state(for: account)
        guard accounts.indices.contains(index), accounts[index].id == account else { return }
        accounts[index] = SettingsAccountState(
            record: accounts[index].record,
            connection: connection,
            nickname: accounts[index].nickname
        )
    }
}

extension XMPPEventKind {
    /// Whether `XMPPRuntime.state(for:)` may answer differently after this event.
    var affectsConnectionState: Bool {
        switch self {
        case .connectionState, .authError, .connError, .disconnected, .accountEnabled, .accountDisabled, .accountRemoved:
            return true

        default:
            return false
        }
    }
}
