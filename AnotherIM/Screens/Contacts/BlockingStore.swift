import Foundation

/// XEP-0191 as the screens read it (NOTIFY.md §4): whether the server has
/// it, and who is blocked, per account.
///
/// `blocking supported` gates the whole surface; `blocking list` is read on
/// `load` and re-read on every `ready`; `blocking Changed` keeps the list
/// live. Block and unblock are notifies, so the list is updated here at once
/// and the event that follows confirms it. Any screen may make one of these
/// (`@StateObject private var blocking = BlockingStore(appEnv: env)`); every
/// instance hears the same events and stays current on its own.
@MainActor
final class BlockingStore: ObservableObject {
    @Published private(set) var blockedByAccount: [BareJID: [BareJID]] = [:]
    @Published private(set) var supportedByAccount: [BareJID: Bool] = [:]
    @Published private(set) var loadedAccounts: Set<BareJID> = []
    @Published private(set) var loadingAccounts: Set<BareJID> = []
    @Published var errorMessage: String?

    private let runtime: XMPPRuntime?
    private var eventsTask: Task<Void, Never>?

    init(runtime: XMPPRuntime?) {
        self.runtime = runtime
    }

    convenience init(appEnv: AppEnvironment) {
        self.init(runtime: try? appEnv.xmppRuntime())
    }

    deinit {
        eventsTask?.cancel()
    }

    // MARK: - Reading

    /// Whether the server confirmed XEP-0191; `false` until `load` answered.
    func supported(account: BareJID) -> Bool {
        supportedByAccount[account] ?? false
    }

    func isLoaded(account: BareJID) -> Bool {
        loadedAccounts.contains(account)
    }

    func isLoading(account: BareJID) -> Bool {
        loadingAccounts.contains(account)
    }

    func blocked(account: BareJID) -> [BareJID] {
        blockedByAccount[account] ?? []
    }

    func isBlocked(_ jid: BareJID, account: BareJID) -> Bool {
        jid != account && blocked(account: account).contains(jid)
    }

    // MARK: - Loading

    /// `blocking supported`, then `blocking list` when the server has it.
    func load(account: BareJID) async {
        guard let runtime else { return }
        startEventsIfNeeded(runtime: runtime)
        guard loadingAccounts.insert(account).inserted else { return }
        defer { loadingAccounts.remove(account) }

        do {
            let supported = try await runtime.api.blockingSupported(account.rawValue)
            supportedByAccount[account] = supported
            if supported {
                let list = try await runtime.api.blockingList(account.rawValue)
                apply(list, account: account)
            } else {
                blockedByAccount[account] = []
            }
            loadedAccounts.insert(account)
        } catch {
            errorMessage = XMPPError.from(error).message
        }
    }

    // MARK: - Writing (requests; `blocking Changed` confirms the list)

    func block(jid: BareJID, account: BareJID) async {
        guard let runtime, jid != account else { return }
        do {
            try await runtime.api.block(account.rawValue, jids: [jid.rawValue])
        } catch {
            errorMessage = XMPPError.from(error).message
            return
        }
        var list = blocked(account: account)
        if !list.contains(jid) {
            list.append(jid)
            blockedByAccount[account] = list
        }
    }

    func unblock(jid: BareJID, account: BareJID) async {
        guard let runtime else { return }
        do {
            try await runtime.api.unblock(account.rawValue, jids: [jid.rawValue])
        } catch {
            errorMessage = XMPPError.from(error).message
            return
        }
        blockedByAccount[account] = blocked(account: account).filter { $0 != jid }
    }

    func unblockAll(account: BareJID) async {
        guard let runtime else { return }
        do {
            try await runtime.api.unblockAll(account.rawValue)
        } catch {
            errorMessage = XMPPError.from(error).message
            return
        }
        blockedByAccount[account] = []
    }

    func forget(account: BareJID) {
        blockedByAccount.removeValue(forKey: account)
        supportedByAccount.removeValue(forKey: account)
        loadedAccounts.remove(account)
    }
}

extension BlockingStore {
    /// The kinds `handle` acts on, picked on the runtime.
    nonisolated static func wants(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .blockingChanged, .connectionState(.ready), .accountRemoved, .accountDisabled:
            return true

        default:
            return false
        }
    }
}

private extension BlockingStore {
    func startEventsIfNeeded(runtime: XMPPRuntime) {
        guard eventsTask == nil else { return }
        eventsTask = Task { @MainActor [weak self] in
            let events = await runtime.events(where: BlockingStore.wants)
            for await event in events {
                guard !Task.isCancelled, let self else { return }
                await self.handle(event)
            }
        }
    }

    func handle(_ event: XMPPEvent) async {
        guard let account = event.account else { return }
        switch event.kind {
        case .blockingChanged(let list):
            apply(list, account: account)
            supportedByAccount[account] = true
            loadedAccounts.insert(account)

        case .connectionState(.ready):
            // Support is only known once connected; a list read before that
            // was the cached one.
            if loadedAccounts.contains(account) {
                loadedAccounts.remove(account)
                await load(account: account)
            }

        case .accountRemoved, .accountDisabled:
            forget(account: account)

        default:
            break
        }
    }

    func apply(_ list: [String], account: BareJID) {
        blockedByAccount[account] = list.compactMap { try? BareJID($0) }.sorted()
    }
}
