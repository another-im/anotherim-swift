import AnotherXMPPC
import Foundation
import SwiftUI

@MainActor
final class AccountSettingsViewModel: ObservableObject {
    @Published private(set) var account: AccountRecord?
    @Published private(set) var connection: XMPPConnectionState = .stopped
    @Published var nickname = ""
    @Published private(set) var savedNickname = ""
    @Published var statusMessage = ""
    @Published private(set) var savedStatusMessage = ""
    @Published private(set) var blocking: BlockingSnapshot?
    @Published private(set) var capabilities: ServerCapabilitiesSnapshot?
    @Published private(set) var registrationChallenge: RegistrationChallenge?
    @Published private(set) var registrationInitialValues: [String: [String]] = [:]
    @Published private(set) var isWorking = false
    @Published var errorMessage: String?

    private let appEnv: AppEnvironment
    private let bareJID: BareJID
    private var eventsTask: Task<Void, Never>?
    private var loadGeneration: UInt64 = 0
    private var nickRefreshRequested = false
    private var registrationContinuation: CheckedContinuation<[String: [String]]?, Never>?

    init(appEnv: AppEnvironment, account: AccountRecord) {
        self.appEnv = appEnv
        bareJID = account.bareJID
        self.account = account
        applyStatusMessage(account.statusMessage)
    }

    deinit {
        eventsTask?.cancel()
    }

    var canEditProfile: Bool {
        account?.enabled == true && connection.permitsOnlineActions
    }

    var canSaveNickname: Bool {
        canEditProfile && normalized(nickname) != normalized(savedNickname)
    }

    var canSaveStatusMessage: Bool {
        account != nil && normalized(statusMessage) != normalized(savedStatusMessage)
    }

    var canUseServerControls: Bool {
        account?.enabled == true && connection.permitsOnlineActions
    }

    func activate() async {
        do {
            let runtime = try appEnv.xmppRuntime()
            await startEventsIfNeeded(runtime: runtime)
            await reload(runtime: runtime)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveNickname() async {
        let value = normalized(nickname) ?? ""
        let succeeded = await perform(requireOnline: true) { runtime, clientID in
            let operationID = try await runtime.setNick(
                value.isEmpty ? nil : value,
                account: self.bareJID
            )
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
        if succeeded {
            savedNickname = value
            nickname = value
        }
    }

    func saveStatusMessage() async {
        guard !isWorking, let account else { return }
        let value = normalized(statusMessage)
        isWorking = true
        defer { isWorking = false }

        do {
            if account.enabled, connection.permitsOnlineActions {
                let runtime = try appEnv.xmppRuntime()
                guard let clientID = await runtime.clientID(for: bareJID) else {
                    throw AccountManagementError.unavailable(bareJID)
                }
                let operationID = try await runtime.setPresenceAvailable(status: value, account: bareJID)
                _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
            }
            try await appEnv.updateAccountStatusMessage(value, for: bareJID)
            savedStatusMessage = value ?? ""
            statusMessage = savedStatusMessage
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshBlocking() async {
        let succeeded = await perform(requireOnline: true) { runtime, clientID in
            let operationID = try await runtime.refreshBlocking(account: self.bareJID)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
        guard succeeded, let runtime = try? appEnv.xmppRuntime() else { return }
        await reloadAccountControls(runtime: runtime)
    }

    func unblock(_ jid: String) async {
        let succeeded = await perform(requireOnline: true) { runtime, clientID in
            let operationID = try await runtime.unblock([jid], account: self.bareJID)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
        guard succeeded, let runtime = try? appEnv.xmppRuntime() else { return }
        await reloadAccountControls(runtime: runtime)
    }

    func unblockAll() async {
        let succeeded = await perform(requireOnline: true) { runtime, clientID in
            let operationID = try await runtime.unblockAll(account: self.bareJID)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
        guard succeeded, let runtime = try? appEnv.xmppRuntime() else { return }
        await reloadAccountControls(runtime: runtime)
    }

    func clearMessageHistory() async -> Bool {
        await perform(requireOnline: false) { runtime, clientID in
            let operationID = try await runtime.clearMessageHistory(account: self.bareJID)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
    }

    func changePassword(_ password: String) async -> Bool {
        guard !password.isEmpty else { return false }
        return await performRegistrationAction(newPassword: password) { runtime in
            try await runtime.changePassword(password, account: self.bareJID)
        } onSuccess: {
            try await self.appEnv.updateAccountPassword(password, for: self.bareJID)
        }
    }

    func deleteAccountFromServer() async -> Bool {
        guard let account else { return false }
        return await performRegistrationAction(newPassword: nil) { runtime in
            try await runtime.unregister(account: self.bareJID)
        } onSuccess: {
            try await self.appEnv.removeAccountLocally(account)
        }
    }

    func removeAccountLocally() async -> Bool {
        guard !isWorking, let account else { return false }
        isWorking = true
        defer { isWorking = false }

        do {
            try await appEnv.removeAccountLocally(account)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func finishRegistrationChallenge(values: [String: [String]]) {
        guard let continuation = registrationContinuation else { return }
        registrationContinuation = nil
        registrationChallenge = nil
        registrationInitialValues = [:]
        continuation.resume(returning: values)
    }

    func cancelRegistrationChallenge() {
        guard let continuation = registrationContinuation else { return }
        registrationContinuation = nil
        registrationChallenge = nil
        registrationInitialValues = [:]
        continuation.resume(returning: nil)
    }
}

private extension AccountSettingsViewModel {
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

    func reload(runtime: XMPPRuntime) async {
        loadGeneration &+= 1
        let generation = loadGeneration

        do {
            account = try await appEnv.accounts().first { $0.bareJID == bareJID }
            guard generation == loadGeneration, let account else { return }
            applyStatusMessage(account.statusMessage)
            connection = await runtime.state(for: bareJID)
            guard generation == loadGeneration else { return }

            guard account.enabled else {
                clearRuntimeState()
                return
            }

            await reloadAccountControls(runtime: runtime)
            if let nick = try? await runtime.nickSnapshot(for: bareJID, account: bareJID) {
                applyNickname(nick.value)
            }
            if connection.permitsOnlineActions {
                await refreshNickIfNeeded(runtime: runtime)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        guard event.account == bareJID else { return }

        if event.kind.affectsConnectionState {
            connection = await runtime.state(for: bareJID)
            if connection.permitsOnlineActions {
                await refreshNickIfNeeded(runtime: runtime)
                await reloadAccountControls(runtime: runtime)
            }
        }

        switch event.kind {
        case .nickChanged(let nick) where nick.jid == bareJID:
            applyNickname(nick.value)

        case .blockingChanged:
            await reloadAccountControls(runtime: runtime)

        default:
            break
        }
    }

    func reloadAccountControls(runtime: XMPPRuntime) async {
        guard await runtime.clientID(for: bareJID) != nil else {
            blocking = nil
            capabilities = nil
            return
        }
        do {
            blocking = try await runtime.blockingSnapshot(for: bareJID)
        } catch {
            blocking = nil
            errorMessage = error.localizedDescription
        }
        do {
            capabilities = try await runtime.serverCapabilitiesSnapshot(for: bareJID)
        } catch {
            capabilities = nil
            errorMessage = error.localizedDescription
        }
    }

    func refreshNickIfNeeded(runtime: XMPPRuntime) async {
        guard !nickRefreshRequested else { return }
        if (try? await runtime.fetchNick(bareJID, account: bareJID)) != nil {
            nickRefreshRequested = true
        }
    }

    func applyNickname(_ value: String?) {
        let shouldReplace = normalized(nickname) == normalized(savedNickname)
        savedNickname = value ?? ""
        if shouldReplace {
            nickname = savedNickname
        }
    }

    func applyStatusMessage(_ value: String?) {
        let shouldReplace = normalized(statusMessage) == normalized(savedStatusMessage)
        savedStatusMessage = value ?? ""
        if shouldReplace {
            statusMessage = savedStatusMessage
        }
    }

    @discardableResult
    func perform(
        requireOnline: Bool,
        operation: (XMPPRuntime, XMPPClientID) async throws -> Void
    ) async -> Bool {
        guard !isWorking, account?.enabled == true else { return false }
        if requireOnline, !connection.permitsOnlineActions {
            return false
        }
        isWorking = true
        defer { isWorking = false }

        do {
            let runtime = try appEnv.xmppRuntime()
            guard let clientID = await runtime.clientID(for: bareJID) else {
                throw AccountManagementError.unavailable(bareJID)
            }
            try await operation(runtime, clientID)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func performRegistrationAction(
        newPassword: String?,
        start: (XMPPRuntime) async throws -> XMPPOperationID,
        onSuccess: () async throws -> Void
    ) async -> Bool {
        guard !isWorking, canUseServerControls else { return false }
        isWorking = true
        defer { isWorking = false }

        do {
            let runtime = try appEnv.xmppRuntime()
            guard let clientID = await runtime.clientID(for: bareJID) else {
                throw AccountManagementError.unavailable(bareJID)
            }
            try await runRegistrationAction(
                runtime: runtime,
                clientID: clientID,
                newPassword: newPassword,
                start: start
            )
            try await onSuccess()
            return true
        } catch is CancellationError {
            return false
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func runRegistrationAction(
        runtime: XMPPRuntime,
        clientID: XMPPClientID,
        newPassword: String?,
        start: (XMPPRuntime) async throws -> XMPPOperationID
    ) async throws {
        let events = await runtime.events()
        let operationID = try await start(runtime)
        _ = try await runtime.waitForCompletion(operationID, clientID: clientID)

        for await event in events {
            try Task.checkCancellation()
            guard event.clientID == clientID else { continue }

            switch event.kind {
            case .registrationChallenge(let challenge):
                guard challenge.kind == .form else {
                    try await cancelRegistration(runtime: runtime, clientID: clientID)
                    throw XMPPError.from(code: AXC_STATUS_UNSUPPORTED)
                }
                guard let values = await requestRegistrationValues(
                    challenge,
                    newPassword: newPassword
                ) else {
                    try await cancelRegistration(runtime: runtime, clientID: clientID)
                    throw CancellationError()
                }
                let submitID = try await runtime.submitRegistration(values: values, for: clientID)
                _ = try await runtime.waitForCompletion(submitID, clientID: clientID)

            case .registrationSucceeded:
                return

            case .registrationFailed(let error):
                throw error

            case .disconnected(let error):
                if let error {
                    throw error
                }
                throw XMPPError.from(code: AXC_STATUS_CLOSED)

            default:
                break
            }
        }

        throw XMPPError.from(code: AXC_STATUS_CLOSED)
    }

    func requestRegistrationValues(
        _ challenge: RegistrationChallenge,
        newPassword: String?
    ) async -> [String: [String]]? {
        registrationContinuation?.resume(returning: nil)
        registrationContinuation = nil
        var values: [String: [String]] = [:]
        for field in challenge.fields where !field.hidden && !field.fixed {
            values[field.variable] = field.values
        }
        if let newPassword, values["password"] != nil {
            values["password"] = [newPassword]
        }
        registrationChallenge = challenge
        registrationInitialValues = values
        return await withCheckedContinuation { continuation in
            registrationContinuation = continuation
        }
    }

    func cancelRegistration(runtime: XMPPRuntime, clientID: XMPPClientID) async throws {
        let operationID = try await runtime.cancelRegistration(for: clientID)
        _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
    }

    func clearRuntimeState() {
        nickname = ""
        savedNickname = ""
        blocking = nil
        capabilities = nil
    }

    func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }
}
