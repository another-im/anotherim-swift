import Foundation

/// one value of an account's sync store and its stamp on libtacky's clock, in microseconds; 0 for a write not answered yet
struct SyncValue: Equatable, Sendable {
    let value: String
    let stamp: Int64
}

/// The accounts' sync stores as the app holds them (anotherim-js state/sync.ts): the keys every
/// client of the user shares (libtacky docs/protocol/sync-0.md §7.1), `draft/<chat>` and
/// `pins/<chat>` among them. libtacky reads none of the values: they are the apps' own JSON.
///
/// An account's keys are read whole when first asked for, page by page, and again at
/// `sync <Synced>`; from then on `sync <Changed>` keeps them, written here or on another device.
/// A write is kept here at once, then sent; libtacky's answer is the entry as stamped.
@MainActor
final class SyncStore: ObservableObject {
    /// a key that moved; `value` nil for one deleted. `remote`: another device wrote it, or a whole read found it
    struct Change: Equatable, Sendable {
        let account: BareJID
        let key: String
        let value: SyncValue?
        let remote: Bool
    }

    private struct Listener {
        let prefix: String
        let tell: @MainActor (Change) -> Void
    }

    /// what a write not answered yet wants the key to be; `value` nil for a delete
    private struct Pending: Equatable {
        let value: String?
    }

    private static let pageSize = 500
    private static let maxPages = 64

    /// bumped on every change, for the views that read through `value`
    @Published private(set) var revision: UInt64 = 0

    private let runtime: XMPPRuntime?
    private let givenAPI: TackyAPI?
    private var data: [BareJID: [String: SyncValue]] = [:]
    private var loaded: Set<BareJID> = []
    private var reading: [BareJID: Task<Void, Never>] = [:]
    /// a read answered while a write is out does not put the older value back
    private var pending: [BareJID: [String: Pending]] = [:]
    /// every change takes the next number; a read begun before a key's last change does not undo it
    private var sequence = 0
    private var changedAt: [BareJID: [String: Int]] = [:]
    /// reads begun, numbered, and the newest one taken per account: an older answer after it is stale
    private var reads = 0
    private var taken: [BareJID: Int] = [:]
    private var listeners: [UUID: Listener] = [:]
    private var eventsTask: Task<Void, Never>?

    init(runtime: XMPPRuntime?, api: TackyAPI? = nil) {
        self.runtime = runtime
        givenAPI = api
    }

    deinit {
        eventsTask?.cancel()
    }

    private var api: TackyAPI? { givenAPI ?? runtime?.api }

    // MARK: - Reading

    /// whether the account's keys were read once
    func isLoaded(_ owner: BareJID) -> Bool {
        loaded.contains(owner)
    }

    /// the value of a key, nil for none; asks for the account's keys when they were never read
    func value(_ owner: BareJID, _ key: String) -> SyncValue? {
        loadIfNeeded(owner)
        return data[owner]?[key]
    }

    /// hear every change of a key under `prefix`, written here or elsewhere, until the answered token is given to `forget`
    func listen(prefix: String, _ tell: @escaping @MainActor (Change) -> Void) -> UUID {
        startEventsIfNeeded()
        let id = UUID()
        listeners[id] = Listener(prefix: prefix, tell: tell)
        return id
    }

    func forget(_ listener: UUID) {
        listeners[listener] = nil
    }

    private func loadIfNeeded(_ owner: BareJID) {
        startEventsIfNeeded()
        guard !loaded.contains(owner), reading[owner] == nil else { return }
        Task { await load(owner) }
    }

    /// Read the account's keys whole: joins a read that is out, unless `fresh` (the store is in step
    /// with the server now), which reads again.
    func load(_ owner: BareJID, fresh: Bool = false) async {
        if let out = reading[owner], !fresh {
            await out.value
            return
        }
        reads += 1
        let number = reads
        let task = Task { await read(owner, number: number) }
        reading[owner] = task
        await task.value
        if reading[owner] == task { reading[owner] = nil }
    }

    private func read(_ owner: BareJID, number: Int) async {
        guard let api else { return }
        let started = sequence
        var got: [String: SyncValue] = [:]
        var after: String?
        do {
            for _ in 0 ..< Self.maxPages {
                let page = try await api.syncList(owner.rawValue, after: after, max: Self.pageSize)
                for entry in page.entries where entry.exists && entry.deleted != true {
                    got[entry.key] = SyncValue(value: entry.value ?? "", stamp: entry.ts ?? 0)
                }
                guard page.more, let last = page.last, !last.isEmpty else { break }
                after = last
            }
        } catch {
            // a backend not open yet: read again at the next ask or at `Synced`
            return
        }
        guard taken[owner] ?? 0 <= number else { return }
        taken[owner] = number
        let was = data[owner] ?? [:]
        for (key, at) in changedAt[owner] ?? [:] where at > started {
            got[key] = was[key]
        }
        for (key, want) in pending[owner] ?? [:] {
            got[key] = want.value.map { SyncValue(value: $0, stamp: got[key]?.stamp ?? 0) }
        }
        data[owner] = got
        loaded.insert(owner)
        for (key, value) in got where was[key]?.value != value.value {
            tell(Change(account: owner, key: key, value: value, remote: true))
        }
        for key in was.keys where got[key] == nil {
            tell(Change(account: owner, key: key, value: nil, remote: true))
        }
        changed()
    }

    // MARK: - Writing

    /// Write a key, or delete it with nil. Kept and told here at once; when libtacky refuses it (a
    /// value past its limits) what was there stands again, told to nobody, and the error is thrown.
    func set(_ owner: BareJID, _ key: String, _ value: String?) async throws {
        guard let api else { throw XMPPError.notRunning }
        let old = data[owner]?[key]
        guard old?.value != value else { return }
        let want = Pending(value: value)
        pending[owner, default: [:]][key] = want
        take(owner, key, value.map { SyncValue(value: $0, stamp: 0) }, remote: false)
        do {
            let entry = if let value {
                try await api.syncSet(owner.rawValue, key: key, value: value)
            } else {
                try await api.syncDelete(owner.rawValue, key: key)
            }
            if pending[owner]?[key] == want { pending[owner]?[key] = nil }
            if let value, data[owner]?[key]?.value == value {
                take(owner, key, SyncValue(value: value, stamp: entry.ts ?? 0), remote: false)
            }
        } catch {
            if pending[owner]?[key] == want { pending[owner]?[key] = nil }
            if data[owner]?[key]?.value == value {
                data[owner]?[key] = old
            }
            Task { await load(owner) }
            throw error
        }
    }

    private func take(_ owner: BareJID, _ key: String, _ value: SyncValue?, remote: Bool) {
        if !remote, let want = pending[owner]?[key], want.value == value?.value {
            pending[owner]?[key] = nil
        }
        let old = data[owner]?[key]
        data[owner, default: [:]][key] = value
        sequence += 1
        changedAt[owner, default: [:]][key] = sequence
        // a write's stamp comes with its answer: the row that orders a draft against the last message waits for it
        guard old != value else { return }
        tell(Change(account: owner, key: key, value: value, remote: remote))
        changed()
    }

    private func tell(_ change: Change) {
        for listener in listeners.values where change.key.hasPrefix(listener.prefix) {
            listener.tell(change)
        }
    }

    private func changed() {
        revision &+= 1
    }

    // MARK: - Events

    nonisolated static func wants(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .syncChanged, .syncSynced, .accountRemoved, .storageDestroyed:
            return true

        default:
            return false
        }
    }

    private func startEventsIfNeeded() {
        guard eventsTask == nil, let runtime else { return }
        eventsTask = Task { @MainActor [weak self] in
            let events = await runtime.events(where: SyncStore.wants)
            for await event in events {
                guard !Task.isCancelled, let self else { return }
                self.handle(event)
            }
        }
    }

    func handle(_ event: XMPPEvent) {
        if case .storageDestroyed = event.kind {
            // every account went with the store: what was read from it is nobody's now
            dropReads(Array(reading.keys))
            data.removeAll()
            loaded.removeAll()
            pending.removeAll()
            changedAt.removeAll()
            changed()
            return
        }
        guard let owner = event.account else { return }
        switch event.kind {
        case .syncChanged(let change):
            guard change.ns == TackyAPI.syncShared, !change.key.isEmpty else { return }
            let value = change.deleted == true ? nil : SyncValue(value: change.value ?? "", stamp: change.ts ?? 0)
            take(owner, change.key, value, remote: change.remote == true)

        case .syncSynced:
            Task { await load(owner, fresh: true) }

        case .accountRemoved:
            dropReads([owner])
            data[owner] = nil
            loaded.remove(owner)
            pending[owner] = nil
            changedAt[owner] = nil
            changed()

        default:
            break
        }
    }

    /// the reads out for these accounts will answer with what is gone: their answers are stale
    private func dropReads(_ owners: [BareJID]) {
        reads += 1
        for owner in owners {
            taken[owner] = reads
            reading[owner] = nil
        }
    }
}
