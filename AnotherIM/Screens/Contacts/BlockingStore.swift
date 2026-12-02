import Foundation

/// XEP-0191 as the screens read it (NOTIFY.md §4): whether the server has
/// it, and who is blocked, per account.
///
/// `blocking supported` gates the whole surface; `blocking list` is read on
/// `load` and re-read on every `ready`; `blocking Changed` keeps the list
/// live. Block and unblock are notifies, so the list is updated here at once
/// and the event that follows confirms it. The app has one
/// (`AppEnvironment.blocking`), every screen reads it. An entry is kept as
/// the server lists it, lowercased: a bare JID, a domain, or a full JID
/// with its resource, which XEP-0191 allows too.
@MainActor
final class BlockingStore: ObservableObject {
    @Published private(set) var blockedByAccount: [BareJID: [String]] = [:]
    @Published private(set) var supportedByAccount: [BareJID: Bool] = [:]
    @Published private(set) var loadedAccounts: Set<BareJID> = []
    @Published private(set) var loadingAccounts: Set<BareJID> = []
    @Published var errorMessage: String?

    private let runtime: XMPPRuntime?
    private var eventsTask: Task<Void, Never>?

    init(runtime: XMPPRuntime?) {
        self.runtime = runtime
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

    func blocked(account: BareJID) -> [String] {
        blockedByAccount[account] ?? []
    }

    /// Whether the list has been read or heard for the account.
    func knows(account: BareJID) -> Bool {
        blockedByAccount[account] != nil
    }

    func isBlocked(_ jid: String, account: BareJID) -> Bool {
        let key = jid.lowercased()
        return key != account.rawValue && blocked(account: account).contains(key)
    }

    func isBlocked(_ jid: BareJID, account: BareJID) -> Bool {
        isBlocked(jid.rawValue, account: account)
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
            errorMessage = ErrorText.message(error)
        }
    }

    // MARK: - Writing (requests; `blocking Changed` confirms the list)

    func block(jid: String, account: BareJID) async {
        let key = jid.lowercased()
        guard let runtime, key != account.rawValue else { return }
        do {
            try await runtime.api.block(account.rawValue, jids: [jid])
        } catch {
            errorMessage = ErrorText.message(error)
            return
        }
        var list = blocked(account: account)
        if !list.contains(key) {
            list.append(key)
            blockedByAccount[account] = list.sorted()
        }
    }

    func unblock(jid: String, account: BareJID) async {
        guard let runtime else { return }
        do {
            try await runtime.api.unblock(account.rawValue, jids: [jid])
        } catch {
            errorMessage = ErrorText.message(error)
            return
        }
        let key = jid.lowercased()
        blockedByAccount[account] = blocked(account: account).filter { $0 != key }
    }

    func unblockAll(account: BareJID) async {
        guard let runtime else { return }
        do {
            try await runtime.api.unblockAll(account.rawValue)
        } catch {
            errorMessage = ErrorText.message(error)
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
    /// The list as the server or `blocking Changed` says it; a screen that heard the event applies it
    /// too, so it never reads the list older than the event it redraws for.
    func apply(_ list: [String], account: BareJID) {
        blockedByAccount[account] = Set(list.map { $0.lowercased() }.filter { !$0.isEmpty }).sorted()
    }

    /// Hears the events from now on, before any screen loads.
    func start() {
        guard let runtime else { return }
        startEventsIfNeeded(runtime: runtime)
    }

    /// The kinds `handle` acts on, picked on the runtime.
    nonisolated static func wants(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .blockingChanged, .connectionState(.ready), .accountRemoved, .accountDisabled, .storageLocked:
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
        if case .storageLocked = event.kind {
            blockedByAccount.removeAll()
            supportedByAccount.removeAll()
            loadedAccounts.removeAll()
            return
        }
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
}
