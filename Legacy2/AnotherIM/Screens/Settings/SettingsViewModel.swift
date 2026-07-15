import AnotherXMPPC
import Foundation
import SwiftUI

struct SettingsAccountState: Equatable, Identifiable {
    let record: AccountRecord
    let connection: XMPPConnectionState

    var id: BareJID {
        record.bareJID
    }
}

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published private(set) var accounts: [SettingsAccountState] = []
    @Published private(set) var selectedAccount: BareJID?
    @Published private(set) var avatar: AvatarSnapshot?
    @Published var fullName = ""
    @Published var nickname = ""
    @Published private(set) var omemoGlobalPolicy = OMEMOPolicy.requireEncrypted
    @Published var errorMessage: String?
    @Published private(set) var isWorking = false

    private let appEnv: AppEnvironment
    private var eventsTask: Task<Void, Never>?

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    deinit {
        eventsTask?.cancel()
    }

    func start() async {
        guard eventsTask == nil else { return }

        do {
            let runtime = try appEnv.xmppRuntime()
            let events = await runtime.events()
            eventsTask = Task { [weak self] in
                for await event in events {
                    guard !Task.isCancelled else { return }
                    await self?.handle(event)
                }
            }
            await reloadAccounts()
        } catch {
            errorMessage = error.localizedDescription
            stop()
        }
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
    }

    func selectAccount(_ bareJID: BareJID) async {
        selectedAccount = bareJID
        await loadProfile(for: bareJID)
    }

    func setEnabled(_ enabled: Bool, for bareJID: BareJID) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }

        do {
            try await appEnv.setAccountEnabled(enabled, for: bareJID)
            await reloadAccounts()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeAccount(_ account: AccountRecord) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }

        do {
            try await appEnv.removeAccount(account)
            await reloadAccounts()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveProfile() async {
        guard let selectedAccount else { return }
        await perform(for: selectedAccount) { runtime, clientID in
            let nickOperation = try await runtime.setNick(
                nickname.nilIfEmpty,
                account: selectedAccount
            )
            _ = try await runtime.waitForCompletion(nickOperation, clientID: clientID)

            let vCardOperation = try await runtime.setVCard(
                VCardUpdate(
                    fullName: fullName.nilIfEmpty,
                    nickname: nickname.nilIfEmpty
                ),
                account: selectedAccount
            )
            _ = try await runtime.waitForCompletion(vCardOperation, clientID: clientID)
        }
    }

    func setAvatar(data: Data, mimeType: String, width: UInt32, height: UInt32) async {
        guard let selectedAccount else { return }
        await perform(for: selectedAccount) { runtime, clientID in
            let operationID = try await runtime.setAvatar(
                AvatarPublish(
                    data: data,
                    mimeType: mimeType,
                    width: width,
                    height: height
                ),
                account: selectedAccount
            )
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
    }

    func clearAvatar() async {
        guard let selectedAccount else { return }
        await perform(for: selectedAccount) { runtime, clientID in
            let operationID = try await runtime.clearAvatar(account: selectedAccount)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
        avatar = nil
    }

    func setOMEMOGlobalPolicy(_ policy: OMEMOPolicy) async {
        guard let selectedAccount else { return }
        await perform(for: selectedAccount) { runtime, clientID in
            let operationID = try await runtime.setOMEMOGlobalPolicy(
                policy,
                account: selectedAccount
            )
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
            omemoGlobalPolicy = try await runtime.omemoGlobalPolicy(for: selectedAccount)
        }
    }

    private func reloadAccounts() async {
        do {
            let records = try await appEnv.accounts()
            let runtime = try appEnv.xmppRuntime()
            var values: [SettingsAccountState] = []
            values.reserveCapacity(records.count)
            for record in records {
                values.append(SettingsAccountState(
                    record: record,
                    connection: await runtime.state(for: record.bareJID)
                ))
            }
            accounts = values

            if let selectedAccount, records.contains(where: { $0.bareJID == selectedAccount }) {
                await loadProfile(for: selectedAccount)
            } else {
                selectedAccount = records.first?.bareJID
                if let selectedAccount {
                    await loadProfile(for: selectedAccount)
                } else {
                    clearProfile()
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadProfile(for account: BareJID) async {
        do {
            let runtime = try appEnv.xmppRuntime()
            let vCard = try? await runtime.vCardSnapshot(for: account, account: account)
            avatar = try? await runtime.avatarSnapshot(for: account, account: account)
            omemoGlobalPolicy = (try? await runtime.omemoGlobalPolicy(for: account)) ?? .requireEncrypted
            fullName = vCard?.fullName ?? ""
            nickname = vCard?.nickname ?? ""

            if await runtime.state(for: account) == .ready {
                _ = try? await runtime.fetchVCard(account, account: account)
                _ = try? await runtime.fetchBookmarks(for: account)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func clearProfile() {
        avatar = nil
        omemoGlobalPolicy = .requireEncrypted
        fullName = ""
        nickname = ""
    }

    private func handle(_ event: XMPPEvent) async {
        guard let account = event.account else { return }

        switch event.kind {
        case .lifecycleChanged(_), .started, .stopped, .sessionReady, .initialSyncComplete, .disconnected(_):
            await refreshConnectionState(for: account)
            if case .initialSyncComplete = event.kind {
                await loadProfile(for: account)
            }

        case .nickChanged(let nick):
            if nick.jid == selectedAccount {
                nickname = nick.value ?? ""
            }

        case .avatarChanged(let jid, let value):
            if account == selectedAccount, jid == selectedAccount {
                avatar = value
            }

        case .vCardChanged(let jid, let value):
            if account == selectedAccount, jid == selectedAccount {
                fullName = value?.fullName ?? ""
                nickname = value?.nickname ?? nickname
            }

        case .omemoDialogsInvalidated:
            if account == selectedAccount,
               let runtime = try? appEnv.xmppRuntime(),
               let policy = try? await runtime.omemoGlobalPolicy(for: account)
            {
                omemoGlobalPolicy = policy
            }

        case .error(let error):
            errorMessage = error.description

        default:
            break
        }
    }

    private func refreshConnectionState(for account: BareJID) async {
        guard let runtime = try? appEnv.xmppRuntime() else { return }
        let state = await runtime.state(for: account)
        if let index = accounts.firstIndex(where: { $0.record.bareJID == account }) {
            accounts[index] = SettingsAccountState(
                record: accounts[index].record,
                connection: state
            )
        }
    }

    private func perform(
        for account: BareJID,
        operation: (XMPPRuntime, XMPPClientID) async throws -> Void
    ) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }

        do {
            let runtime = try appEnv.xmppRuntime()
            guard let clientID = await runtime.clientID(for: account) else {
                throw XMPPError.from(code: AXC_ERROR_NOT_FOUND)
            }
            try await operation(runtime, clientID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
