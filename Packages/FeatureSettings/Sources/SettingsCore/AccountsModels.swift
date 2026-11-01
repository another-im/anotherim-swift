import AnotherModels
import Foundation
import Observation

/// The accounts on the settings root, each with its connection.
@MainActor
@Observable
public final class AccountsListModel {
    public private(set) var accounts: [Account] = []
    public var error: String?

    private let client: AccountsClient
    private var generation = 0

    public init(client: AccountsClient) {
        self.client = client
    }

    /// Load, then follow every change until the task is cancelled.
    public func watch() async {
        await load()
        for await _ in client.changes() {
            await load()
        }
    }

    public func load() async {
        generation += 1
        let mine = generation
        do {
            let accounts = try await client.list()
            guard mine == generation else { return }
            self.accounts = accounts
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// One account's page: its profile, status, connection and the ways to
/// remove it. A reload never overwrites what the person is typing.
@MainActor
@Observable
public final class AccountModel {
    public let jid: String
    public private(set) var details: AccountDetails?
    /// The account went away (removed here or elsewhere).
    public private(set) var isGone = false
    public private(set) var isWorking = false
    public var nicknameDraft = ""
    public var statusDraft = ""
    public var error: String?
    /// Switching off the last account that is on waits for the person to
    /// confirm: it sends the app back to the welcome screen.
    public var pendingDisable = false
    public private(set) var avatar: Data?

    private let client: AccountsClient
    private var savedNickname = ""
    private var savedStatus = ""

    public init(jid: String, client: AccountsClient) {
        self.jid = jid
        self.client = client
    }

    public var isNicknameChanged: Bool { trimmed(nicknameDraft) != savedNickname && !trimmed(nicknameDraft).isEmpty }
    public var isStatusChanged: Bool { trimmed(statusDraft) != savedStatus }

    public func watch() async {
        await load()
        for await _ in client.changes() {
            await load()
        }
    }

    public func load() async {
        do {
            guard let details = try await client.details(jid) else {
                isGone = true
                return
            }
            self.details = details
            if nicknameDraft == savedNickname { nicknameDraft = details.account.name }
            savedNickname = details.account.name
            if statusDraft == savedStatus { statusDraft = details.status }
            savedStatus = details.status
            avatar = client.avatar(jid)
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    public func saveNickname() async {
        let nickname = trimmed(nicknameDraft)
        await perform(online: true) { try await $0.setNickname(self.jid, nickname) }
    }

    public func saveStatus() async {
        let status = trimmed(statusDraft)
        await perform(online: false) { try await $0.setStatus(self.jid, status) }
    }

    /// The switch moved.
    public func setEnabled(_ on: Bool) async {
        if !on, let others = try? await client.list(), !others.contains(where: { $0.jid != jid && $0.connection != .disabled }) {
            pendingDisable = true
            return
        }
        await perform(online: false) { try await $0.setEnabled(self.jid, on) }
    }

    public func confirmDisable() async {
        pendingDisable = false
        await perform(online: false) { try await $0.setEnabled(self.jid, false) }
    }

    /// False, and nothing sent, unless the address is empty or ws(s)://host.
    @discardableResult
    public func setWebsocketURL(_ text: String) async -> Bool {
        let url = trimmed(text)
        guard Self.isWebsocketURL(url) else { return false }
        await perform(online: false) { await $0.setWebsocketURL(self.jid, url) }
        return true
    }

    public func setPassword(_ password: String, atServer: Bool) async {
        await perform(online: atServer) { try await $0.setPassword(self.jid, password, atServer) }
    }

    public func publishAvatar(_ data: Data) async {
        await perform(online: true) { try await $0.publishAvatar(self.jid, data) }
    }

    public func clearAvatar() async {
        await perform(online: true) { try await $0.clearAvatar(self.jid) }
    }

    public func clearHistory() async {
        await perform(online: false) { try await $0.clearHistory(self.jid) }
    }

    public func remove() async {
        await perform(online: false) { try await $0.remove(self.jid) }
    }

    public func deleteFromServer() async {
        await perform(online: true) { try await $0.deleteFromServer(self.jid) }
    }

    /// Empty (TCP) or a ws:// or wss:// address with a host.
    public static func isWebsocketURL(_ text: String) -> Bool {
        guard !text.isEmpty else { return true }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty else { return false }
        return scheme == "ws" || scheme == "wss"
    }

    private func perform(online: Bool, _ action: @escaping @MainActor (AccountsClient) async throws -> Void) async {
        guard !isWorking, let details else { return }
        guard !online || details.isOnline else {
            error = Self.offline
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            try await action(client)
            await load()
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// `AccountManagementError.unavailable`'s words.
    static let offline = "This account is unavailable. Enable it and wait for the connection."

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The addresses an account blocks (XEP-0191).
@MainActor
@Observable
public final class BlockedModel {
    public enum State: Equatable, Sendable {
        case loading
        /// The server cannot block.
        case unsupported
        case loaded([String])
    }

    public private(set) var state = State.loading
    public var error: String?

    private let jid: String
    private let client: AccountsClient

    public init(jid: String, client: AccountsClient) {
        self.jid = jid
        self.client = client
    }

    public func load() async {
        do {
            state = try await client.blocked(jid).map { .loaded($0.sorted()) } ?? .unsupported
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// `jids` nil unblocks everyone.
    public func unblock(_ jids: [String]?) async {
        guard case .loaded(let list) = state else { return }
        do {
            try await client.unblock(jid, jids)
            state = .loaded(jids.map { gone in list.filter { !gone.contains($0) } } ?? [])
        } catch {
            self.error = error.localizedDescription
        }
    }
}
