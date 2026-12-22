import Foundation

/// Someone Blocked contacts lists: an entry of the block list as it stands there, a contact's address or a room's
/// `room/nick`, or a person hidden in a room by a key of the sync store (`ChatHiddenSenders`), as Block in a room's
/// private chat hides them (`PrivateChatBlock`). Unblock takes away exactly it.
struct BlockedEntry: Identifiable, Hashable, Sendable {
    /// the entry, or the key
    let id: String
    /// the address, or `room/nick` with the nick they were hidden under
    let title: String
    var isHidden = false

    init(jid: String) {
        id = jid
        title = jid.withoutInvisibleControls
    }

    init?(hideKey key: String, value: String) {
        let parts = key.dropFirst(TackyAPI.hidePrefix.count).split(separator: "/", maxSplits: 1).map(String.init)
        guard key.hasPrefix(TackyAPI.hidePrefix), parts.count == 2, let colon = parts[1].firstIndex(of: ":") else { return nil }
        let nick = ChatHiddenSenders.nick(ofValue: value)
        id = key
        title = "\(parts[0])/\(nick.isEmpty ? String(parts[1][parts[1].index(after: colon)...]) : nick)".withoutInvisibleControls
        isHidden = true
    }

    /// An entry to compare by: the address in lowercase, a nick as it is, since two nicks may differ in case alone.
    static func folded(_ jid: String) -> String {
        guard let slash = jid.firstIndex(of: "/") else { return jid.lowercased() }
        return jid[..<slash].lowercased() + jid[slash...]
    }
}

/// Blocked contacts' list (NOTIFY.md §4): whether the server blocks (XEP-0191), and who is blocked or hidden in a
/// room, per account.
///
/// Read on `load` and again on every `ready`; `blocking Changed` and the hide keys' changes keep it live.
@MainActor
final class BlockingStore: ObservableObject {
    @Published private(set) var blockedByAccount: [BareJID: [BlockedEntry]] = [:]
    @Published private(set) var hiddenByAccount: [BareJID: [BlockedEntry]] = [:]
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

    /// Everyone there is an Unblock for, by name.
    func entries(account: BareJID) -> [BlockedEntry] {
        ((blockedByAccount[account] ?? []) + (hiddenByAccount[account] ?? [])).sorted { ($0.title, $0.id) < ($1.title, $1.id) }
    }

    // MARK: - Loading

    /// `blocking supported`, then `blocking list` when the server has it; the hidden people whether it has or not.
    func load(account: BareJID) async {
        guard let runtime else { return }
        startEventsIfNeeded(runtime: runtime)
        guard loadingAccounts.insert(account).inserted else { return }
        defer { loadingAccounts.remove(account) }

        do {
            let supported = try await runtime.api.blockingSupported(account.rawValue)
            supportedByAccount[account] = supported
            blockedByAccount[account] = supported ? try await runtime.api.blockingList(account.rawValue).map(BlockedEntry.init(jid:)) : []
            await runtime.api.syncEnsureLoaded(account.rawValue)
            readHidden(account)
            loadedAccounts.insert(account)
        } catch {
            errorMessage = XMPPError.from(error).message
        }
    }

    // MARK: - Writing

    func unblock(_ entry: BlockedEntry, account: BareJID) async {
        await write(account) { api in
            if entry.isHidden {
                try await api.syncDelete(account.rawValue, key: entry.id)
            } else {
                try await api.unblock(account.rawValue, jids: [entry.id])
            }
        }
    }

    func unblockAll(account: BareJID) async {
        let hidden = hiddenByAccount[account] ?? []
        let blocks = blockedByAccount[account]?.isEmpty == false
        await write(account) { api in
            if blocks { try await api.unblockAll(account.rawValue) }
            for entry in hidden { try await api.syncDelete(account.rawValue, key: entry.id) }
        }
    }

    /// `blocking Changed` confirms the list; the keys are read as they stand now.
    private func write(_ account: BareJID, _ change: (TackyAPI) async throws -> Void) async {
        guard let runtime else { return }
        do {
            try await change(runtime.api)
        } catch {
            errorMessage = XMPPError.from(error).message
        }
        readHidden(account)
    }

    func forget(account: BareJID) {
        blockedByAccount.removeValue(forKey: account)
        hiddenByAccount.removeValue(forKey: account)
        supportedByAccount.removeValue(forKey: account)
        loadedAccounts.remove(account)
    }
}

extension BlockingStore {
    /// The kinds `handle` acts on, picked on the runtime.
    nonisolated static func wants(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .blockingChanged, .hiddenSenders, .connectionState(.ready), .accountRemoved, .accountDisabled:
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
            blockedByAccount[account] = list.map(BlockedEntry.init(jid:))
            supportedByAccount[account] = true
            loadedAccounts.insert(account)

        case .hiddenSenders:
            readHidden(account)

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

    func readHidden(_ account: BareJID) {
        guard let runtime else { return }
        let now = runtime.api.sync.entries(account.rawValue, prefix: TackyAPI.hidePrefix)
            .compactMap { BlockedEntry(hideKey: $0.key, value: $0.value.value) }
        if Set(now) != Set(hiddenByAccount[account] ?? []) { hiddenByAccount[account] = now }
    }
}
