import Foundation
import SwiftUI

enum ContactsListScreenChangingPhase: Equatable {
    case idle
    /// A write was refused; the backend's words.
    case changingError(String)
}

// MARK: - Model
/// The roster of every enabled account, the requests heard from `roster
/// Subscribe`, each contact's best presence and a display name (roster name,
/// then `nick get`, then the public vCard), and who is blocked.
///
/// The roster is `roster get`, re-read on `roster Changed` and on every
/// `ready`; presence is `presence get` per contact, one contact re-read on
/// `presence Changed {jid}`, all of them on an empty `jid`, all forgotten on
/// `action == "clear"`. What was read is kept while the tab is away, its
/// events only noting what changed (`Due`), and coming back reads that alone.
/// Subscription requests are only ever heard: the
/// backend re-sends the open ones at login (porting guide D2), before this
/// screen may listen, so the runtime keeps them from launch and `load`
/// starts from its list (BUG_84). Every write is a notify; a refusal comes
/// back as an `error` event.
@MainActor
final class ContactsListViewModel: ObservableObject {
    @Published private(set) var contacts: [BareJID: [RosterContactSnapshot]] = [:]
    /// Each account's contacts by group, as the search leaves them, and
    /// every group it has whatever the search (for the menus): worked out
    /// with `contacts`, not in the list's body, which a presence redraws.
    @Published private(set) var sections: [BareJID: [ContactGroups.Section]] = [:]
    @Published private(set) var groupNames: [BareJID: [String]] = [:]
    @Published private(set) var displayNames: [BareJID: [BareJID: String]] = [:]
    @Published private(set) var presences: [BareJID: [BareJID: PresenceContactSnapshot]] = [:]
    @Published private(set) var subscriptionRequests: [BareJID: Set<BareJID>] = [:]
    @Published private(set) var blockedJIDs: [BareJID: Set<BareJID>] = [:]
    @Published private(set) var blockingSupported: Set<BareJID> = []
    @Published private(set) var changingPhase: ContactsListScreenChangingPhase = .idle
    @Published private(set) var hasLoaded = false
    @Published var searchString = "" {
        didSet {
            guard searchString != oldValue else { return }
            applyFilter()
        }
    }

    private struct ContactKey: Hashable {
        let owner: BareJID
        let jid: BareJID
    }

    /// What of an account changed since it was read.
    private struct Due {
        var roster = false
        var blocking = false
        var names = false
        var everyPresence = false
        var presences: Set<BareJID> = []
        var nicks: Set<BareJID> = []
        /// asked for by the person: a refusal is said
        var isAsked = false

        static let everything = Due(roster: true, blocking: true, names: true, everyPresence: true)
    }

    private let appEnv: AppEnvironment
    private var allContacts: [BareJID: [RosterContactSnapshot]] = [:]
    private var enabledOwners: Set<BareJID> = []
    private var nicks: [ContactKey: String] = [:]
    private var vCards: [ContactKey: VCardSnapshot] = [:]
    /// asked of their servers since the last sign-in, an answer or none
    private var vCardFetches: Set<ContactKey> = []
    private var vCardQueue: [ContactKey] = []
    private var vCardsOut = 0
    /// a burst of names lands in one redraw
    private var nameFlushes: [BareJID: Task<Void, Never>] = [:]
    private var eventsTask: Task<Void, Never>?
    private var isShown = false
    private var due: [BareJID: Due] = [:]
    /// one per account, so an account whose reads wait holds no other's
    private var workers: [BareJID: Task<Void, Never>] = [:]
    /// Group changes sent and not seen in the roster yet, by account and
    /// contact: drawn as asked until the roster push shows them (ContactGroups).
    private var pendingGroups: [BareJID: [BareJID: PendingGroups]] = [:]
    private var groupBatch: UInt64 = 0

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    deinit {
        eventsTask?.cancel()
    }

    func activate() async {
        isShown = true
        if eventsTask == nil {
            do {
                let runtime = try appEnv.xmppRuntime()
                // Only what `handle` reads, picked before the main actor is woken.
                let events = await runtime.events { event in
                    switch event.kind {
                    case .connectionState(.ready), .rosterChanged, .rosterSubscribe, .presenceChanged, .nickChanged, .vcardUpdate, .blockingChanged, .backendError:
                        return true

                    default:
                        return false
                    }
                }
                guard eventsTask == nil else { return }
                eventsTask = Task { @MainActor [weak self] in
                    for await event in events {
                        guard !Task.isCancelled, let self else { return }
                        handle(event)
                    }
                }
            } catch {
                hasLoaded = true
                changingPhase = .changingError(XMPPError.from(error).message)
                return
            }
        }

        if hasLoaded, !enabledOwners.isEmpty {
            await readDue()
        } else {
            await refresh()
        }
    }

    /// The tab was left: its events only note what `activate` is to read.
    func deactivate() {
        isShown = false
    }

    func accountsDidChange() async {
        await refresh()
    }

    /// Re-read everything from the backend's cache, at once or when the tab is next shown.
    func refresh() async {
        do {
            let owners = Set(try await appEnv.accounts().filter(\.enabled).map(\.bareJID))
            enabledOwners = owners
            pruneOwners(keeping: owners)
        } catch {
            hasLoaded = true
            changingPhase = .changingError(XMPPError.from(error).message)
            return
        }
        for owner in enabledOwners {
            due[owner] = .everything
            due[owner]?.isAsked = true
        }
        if enabledOwners.isEmpty { hasLoaded = true }
        await readDue()
    }

    /// Pull to refresh: ask every server for its roster again (`roster
    /// request`), then re-read; the answer also arrives as `roster Changed`.
    func requestRosters() async {
        guard let runtime = try? appEnv.xmppRuntime() else { return }
        for owner in enabledOwners.sorted() {
            await runtime.api.rosterRequest(owner.rawValue)
        }
        await refresh()
    }

    var visibleOwners: [BareJID] {
        let contactOwners = contacts.reduce(into: Set<BareJID>()) { result, entry in
            if !entry.value.isEmpty {
                result.insert(entry.key)
            }
        }
        let requestOwners = subscriptionRequests.reduce(into: Set<BareJID>()) { result, entry in
            if !requestOnlyJIDs(for: entry.key).isEmpty {
                result.insert(entry.key)
            }
        }
        return contactOwners.union(requestOwners).sorted()
    }

    var hasVisibleRows: Bool {
        !visibleOwners.isEmpty
    }

    func displayName(for jid: BareJID, owner: BareJID) -> String {
        displayNames[owner]?[jid]
            ?? jid.localpart
            ?? jid.rawValue
    }

    /// Requests from people who are not in the roster: shown above the contacts.
    func requestOnlyJIDs(for owner: BareJID) -> [BareJID] {
        let rosterJIDs = Set(allContacts[owner, default: []].map(\.jid))
        return subscriptionRequests[owner, default: []]
            .filter {
                $0 != owner
                    && !rosterJIDs.contains($0)
                    && matchesSearch($0, owner: owner)
            }
            .sorted()
    }

    func isBlocked(_ jid: BareJID, owner: BareJID) -> Bool {
        jid != owner && blockedJIDs[owner, default: []].contains(jid)
    }

    func isBlockingSupported(owner: BareJID) -> Bool {
        blockingSupported.contains(owner)
    }

    func resetPhase() {
        changingPhase = .idle
    }
}

// MARK: - Subscriptions and contacts manipulating
extension ContactsListViewModel {
    /// Ask to see their presence as their page does: `roster subscribe` for a contact in the
    /// roster, whose item (name, groups) stays as it is; `roster add` for one who is not.
    func requestSubscription(owner: BareJID, jid: BareJID) async {
        let inRoster = allContacts[owner, default: []].contains { $0.jid == jid }
        await perform(owner: owner) { runtime in
            if inRoster {
                await runtime.api.rosterSubscribe(owner.rawValue, jid: jid.rawValue)
            } else {
                await runtime.api.rosterAdd(owner.rawValue, jid: jid.rawValue)
            }
        }
    }

    /// Accept a request in one action (the user's report of 2026-11-18):
    /// `roster approve` lets them see us and asks to see them back unless we
    /// already do or asked (libtacky 1.2.23), and their client, or their
    /// server's pre-approval, answers that without a question. A name we
    /// know for someone not in the roster goes in first as their item's;
    /// `roster add` beside it would ask a second time.
    func approveSubscription(owner: BareJID, jid: BareJID) async {
        let succeeded = await perform(owner: owner) { runtime in
            await Self.accept(runtime.api, owner: owner, jid: jid)
            await runtime.forgetSubscriptionRequest(jid, account: owner)
        }
        if succeeded {
            subscriptionRequests[owner]?.remove(jid)
        }
    }

    /// An accepted request is `approve` alone, which asks back by itself.
    /// The name a stranger chose for themselves is never written into the
    /// roster: it stays what they publish, shown until the user names them
    /// (anotherim-js views/request-bar.ts).
    nonisolated static func accept(_ api: TackyAPI, owner: BareJID, jid: BareJID) async {
        await api.rosterApprove(owner.rawValue, jid: jid.rawValue)
    }

    /// Decline a request, stop sharing presence, or revoke a pre-approval:
    /// all `roster deny`.
    func rejectSubscription(owner: BareJID, jid: BareJID) async {
        let succeeded = await perform(owner: owner) { runtime in
            await runtime.api.rosterDeny(owner.rawValue, jid: jid.rawValue)
            await runtime.forgetSubscriptionRequest(jid, account: owner)
        }
        if succeeded {
            subscriptionRequests[owner]?.remove(jid)
        }
    }

    /// Cancel our request, or stop receiving their presence: `roster unsubscribe`.
    func unsubscribe(owner: BareJID, jid: BareJID) async {
        _ = await perform(owner: owner) { runtime in
            await runtime.api.rosterUnsubscribe(owner.rawValue, jid: jid.rawValue)
        }
    }

    func removeContact(owner: BareJID, jid: BareJID) async {
        _ = await perform(owner: owner) { runtime in
            await runtime.api.rosterRemove(owner.rawValue, jid: jid.rawValue)
        }
    }

    func block(owner: BareJID, jid: BareJID) async {
        guard jid != owner else { return }
        let succeeded = await perform(owner: owner) { runtime in
            try await runtime.api.block(owner.rawValue, jids: [jid.rawValue])
        }
        if succeeded {
            blockedJIDs[owner, default: []].insert(jid)
        }
    }

    func unblock(owner: BareJID, jid: BareJID) async {
        let succeeded = await perform(owner: owner) { runtime in
            try await runtime.api.unblock(owner.rawValue, jids: [jid.rawValue])
        }
        if succeeded {
            blockedJIDs[owner]?.remove(jid)
        }
    }
}

// MARK: - Loading and handling
private extension ContactsListViewModel {
    func readDue() async {
        for owner in enabledOwners { work(owner) }
        for worker in workers.values { await worker.value }
    }

    private func note(_ owner: BareJID, _ change: (inout Due) -> Void) {
        change(&due[owner, default: Due()])
        work(owner)
    }

    /// Read what is due of an account, and what falls due meanwhile, while the tab is shown.
    func work(_ owner: BareJID) {
        guard isShown, workers[owner] == nil, due[owner] != nil, let api = try? appEnv.api() else { return }
        workers[owner] = Task { [weak self] in
            while let self, isShown, let next = self.due.removeValue(forKey: owner), enabledOwners.contains(owner) {
                await read(next, of: owner, api: api)
            }
            self?.workers[owner] = nil
        }
    }

    private func read(_ due: Due, of owner: BareJID, api: TackyAPI) async {
        if due.roster {
            do {
                try await loadRoster(for: owner, api: api)
            } catch {
                if due.isAsked { changingPhase = .changingError(XMPPError.from(error).message) }
            }
            await loadSubscriptionRequests(for: owner)
            hasLoaded = true
        }
        if due.blocking { await loadBlocking(for: owner, api: api) }
        let seen = allContacts[owner, default: []].filter { $0.subscription == .to || $0.subscription == .both }.map(\.jid)
        await readPresences(of: seen.filter {
            due.everyPresence || due.presences.contains($0) || (due.roster && presences[owner]?[$0] == nil)
        }, for: owner, api: api)
        if due.roster || due.names || !due.nicks.isEmpty { await readNames(for: owner, changed: due.nicks, api: api) }
    }

    func loadRoster(for owner: BareJID, api: TackyAPI) async throws {
        let rows = try await api.rosterGet(owner.rawValue)
        guard enabledOwners.contains(owner) else { return }
        let items = RosterSnapshot(rows).items.filter { $0.jid != owner }
        updateContacts(items: items, for: owner)
        // Approved elsewhere (another device): they see our presence now.
        for item in items where item.subscription == .from || item.subscription == .both {
            if subscriptionRequests[owner]?.remove(item.jid) != nil {
                await (try? appEnv.xmppRuntime())?.forgetSubscriptionRequest(item.jid, account: owner)
            }
        }
    }

    /// The runtime's list replaces ours: every event this screen heard went
    /// through it first, and `loadRoster` has dropped the ones approved elsewhere.
    func loadSubscriptionRequests(for owner: BareJID) async {
        guard let requests = await (try? appEnv.xmppRuntime())?.subscriptionRequests(for: owner), enabledOwners.contains(owner) else { return }
        subscriptionRequests[owner] = Set(requests.keys)
        for (jid, nick) in requests {
            let key = ContactKey(owner: owner, jid: jid)
            if nicks[key] == nil, let nick = normalized(nick) {
                nicks[key] = nick
            }
        }
    }

    func loadBlocking(for owner: BareJID, api: TackyAPI) async {
        let supported = (try? await api.blockingSupported(owner.rawValue)) ?? false
        guard enabledOwners.contains(owner) else { return }
        if supported {
            blockingSupported.insert(owner)
            if let list = try? await api.blockingList(owner.rawValue), enabledOwners.contains(owner) {
                updateBlocking(list, for: owner)
            }
        } else {
            blockingSupported.remove(owner)
            blockedJIDs[owner] = []
        }
    }

    /// Never awaits: a read is the account's worker's, so no answer holds the events behind this one.
    func handle(_ event: XMPPEvent) {
        guard let owner = event.account, enabledOwners.contains(owner) else { return }

        switch event.kind {
        case .connectionState(.ready):
            // the cards that did not come are asked for again
            vCardFetches = vCardFetches.filter { $0.owner != owner || vCards[$0] != nil }
            note(owner) { $0 = .everything }

        case .rosterChanged:
            note(owner) { $0.roster = true }

        case .rosterSubscribe(let jidText, let type, let nick, _, let preauth):
            guard let jid = try? BareJID(jidText), jid != owner else { return }
            switch type {
            case "subscribe":
                guard !preauth else { return }
                subscriptionRequests[owner, default: []].insert(jid)
                let key = ContactKey(owner: owner, jid: jid)
                if nicks[key] == nil, let nick = normalized(nick) {
                    nicks[key] = nick
                }
                note(owner) { $0.names = true }

            case "unsubscribe", "unsubscribed":
                subscriptionRequests[owner]?.remove(jid)

            default:
                break
            }

        case .presenceChanged(let jidText):
            if event.raw.args["action"].stringValue == "clear" {
                due[owner]?.presences = []
                presences[owner] = [:]
                // a read out now may still answer with what was
                if workers[owner] != nil { note(owner) { $0.everyPresence = true } }
            } else if jidText.isEmpty {
                note(owner) { $0.everyPresence = true }
            } else if let jid = try? BareJID(Self.bare(jidText)), jid != owner {
                note(owner) { $0.presences.insert(jid) }
            }

        case .nickChanged(let jidText):
            guard let jid = try? BareJID(jidText), jid != owner else { return }
            note(owner) { $0.nicks.insert(jid) }

        case .vcardUpdate:
            // our own card names nobody here
            guard let jid = try? BareJID(event.raw.jid), jid != owner else { return }
            vCardFetches.remove(ContactKey(owner: owner, jid: jid))
            note(owner) { $0.names = true }

        case .blockingChanged(let list):
            blockingSupported.insert(owner)
            updateBlocking(list, for: owner)

        case .backendError(let message):
            let module = event.raw.args["module"].stringValue
            if isShown, module == "roster" || module == "blocking" {
                changingPhase = .changingError(message)
            }

        default:
            break
        }
    }

    /// `ask` for each at once, a screenful at a time, each screenful's answers landing together.
    private func inChunks<Answer: Sendable>(
        _ jids: [BareJID], ask: @escaping @Sendable (BareJID) async -> Answer?, land: ([BareJID: Answer]) -> Void
    ) async {
        for start in stride(from: 0, to: jids.count, by: Self.chunk) {
            let answers = await withTaskGroup(of: (BareJID, Answer?).self) { group in
                for jid in jids[start ..< min(start + Self.chunk, jids.count)] {
                    group.addTask { (jid, await ask(jid)) }
                }
                var answers: [BareJID: Answer] = [:]
                for await (jid, answer) in group { answers[jid] = answer }
                return answers
            }
            land(answers)
        }
    }

    private static var chunk: Int { 40 }

    // MARK: Presence

    func readPresences(of jids: [BareJID], for owner: BareJID, api: TackyAPI) async {
        await inChunks(jids) { jid in
            guard let best = try? await api.presenceGet(owner.rawValue, jid: jid.rawValue) else { return nil }
            return best.isOnline ? Self.makePresence(jid: jid, best: best) : .offline(jid)
        } land: { (answers: [BareJID: PresenceContactSnapshot]) in
            guard enabledOwners.contains(owner) else { return }
            let next = presences[owner, default: [:]].merging(answers) { $1 }
            if next != presences[owner] { presences[owner] = next }
        }
    }

    /// The row draws the best device alone (`presence get`); each of them is their page's.
    nonisolated static func makePresence(jid: BareJID, best: TackyPresence) -> PresenceContactSnapshot {
        let show = PresenceShow(wire: best.show)
        let status = best.status.isEmpty ? nil : best.status
        let device = PresenceResourceSnapshot(fullJID: jid.rawValue, resource: "", show: show, status: status, priority: best.priority)
        return PresenceContactSnapshot(
            jid: jid, selectedFullJID: device.fullJID, show: show, status: status, priority: best.priority, resources: [device]
        )
    }

    static func bare(_ jid: String) -> String {
        guard let slash = jid.firstIndex(of: "/") else { return jid }
        return String(jid[..<slash])
    }

    // MARK: Names

    func updateContacts(items: [RosterContactSnapshot], for owner: BareJID) {
        allContacts[owner] = items.sorted()
        confirmPendingGroups(for: owner)
        applyFilter()
    }

    /// Roster name first; otherwise `nick get`, then the public vCard; the
    /// rest fall back to the localpart in `displayName`. The cards come from
    /// each person's own server, beside the page and a few at a time.
    func readNames(for owner: BareJID, changed: Set<BareJID>, api: TackyAPI) async {
        recomputeDisplayNames(for: owner)
        let unnamed = nameless(in: owner)
        await inChunks(unnamed.filter { changed.contains($0) || nicks[ContactKey(owner: owner, jid: $0)] == nil }) { jid in
            try? await api.nickGet(owner.rawValue, jid: jid.rawValue)
        } land: { answers in
            guard enabledOwners.contains(owner) else { return }
            for (jid, nick) in answers { nicks[ContactKey(owner: owner, jid: jid)] = normalized(nick) ?? "" }
            recomputeDisplayNames(for: owner)
        }
        guard enabledOwners.contains(owner) else { return }
        for key in unnamed.map({ ContactKey(owner: owner, jid: $0) }) where nicks[key]?.isEmpty == true && vCardFetches.insert(key).inserted {
            vCardQueue.append(key)
        }
        fetchVCards(api: api)
    }

    /// The people of the list with no name in the roster.
    private func nameless(in owner: BareJID) -> [BareJID] {
        let named = Set(allContacts[owner, default: []].filter { normalized($0.name) != nil }.map(\.jid))
        return listed(in: owner).subtracting(named).sorted()
    }

    private func listed(in owner: BareJID) -> Set<BareJID> {
        Set(allContacts[owner, default: []].map(\.jid))
            .union(subscriptionRequests[owner, default: []])
            .subtracting([owner])
    }

    private func fetchVCards(api: TackyAPI) {
        while vCardsOut < Self.vCardsAtOnce, !vCardQueue.isEmpty {
            let key = vCardQueue.removeFirst()
            guard enabledOwners.contains(key.owner) else { continue }
            vCardsOut += 1
            Task { [weak self] in
                let info = try? await api.vcardFetch(key.owner.rawValue, jid: key.jid.rawValue, timeout: Self.vCardTimeout)
                guard let self else { return }
                vCardsOut -= 1
                if let info, enabledOwners.contains(key.owner) {
                    vCards[key] = VCardSnapshot(jid: key.jid, info)
                    showNamesSoon(key.owner)
                }
                fetchVCards(api: api)
            }
        }
    }

    private static var vCardsAtOnce: Int { 4 }
    /// a server that says nothing is given up, and asked again after the next sign-in
    private static var vCardTimeout: Duration { .seconds(15) }

    private func showNamesSoon(_ owner: BareJID) {
        guard nameFlushes[owner] == nil else { return }
        nameFlushes[owner] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard let self else { return }
            nameFlushes[owner] = nil
            if enabledOwners.contains(owner) { recomputeDisplayNames(for: owner) }
        }
    }

    func recomputeDisplayNames(for owner: BareJID) {
        // the engine and Swift may differ on whether two addresses are one: the first stays
        let roster = Dictionary(allContacts[owner, default: []].map { ($0.jid, $0.name) }) { first, _ in first }
        var values: [BareJID: String] = [:]
        for jid in listed(in: owner) {
            let key = ContactKey(owner: owner, jid: jid)
            values[jid] = normalized(roster[jid] ?? nil)
                ?? normalized(nicks[key])
                ?? normalized(vCards[key]?.fullName)
                ?? normalized(vCards[key]?.nickname)
        }
        guard values != displayNames[owner] else { return }
        displayNames[owner] = values
        applyFilter()
    }

    // MARK: Writes

    /// Send a write for one account. The frames are notifies; what can fail
    /// here is the backend being gone or the account offline.
    @discardableResult
    func perform(owner: BareJID, operation: (XMPPRuntime) async throws -> Void) async -> Bool {
        guard enabledOwners.contains(owner) else { return false }
        do {
            let runtime = try appEnv.xmppRuntime()
            guard await runtime.state(for: owner).permitsOnlineActions else {
                throw XMPPError.offline
            }
            try await operation(runtime)
            return enabledOwners.contains(owner)
        } catch {
            if enabledOwners.contains(owner) {
                changingPhase = .changingError(XMPPError.from(error).message)
            }
            return false
        }
    }

    // MARK: Bookkeeping

    func pruneOwners(keeping owners: Set<BareJID>) {
        allContacts = allContacts.filter { owners.contains($0.key) }
        contacts = contacts.filter { owners.contains($0.key) }
        displayNames = displayNames.filter { owners.contains($0.key) }
        presences = presences.filter { owners.contains($0.key) }
        subscriptionRequests = subscriptionRequests.filter { owners.contains($0.key) }
        blockedJIDs = blockedJIDs.filter { owners.contains($0.key) }
        blockingSupported = blockingSupported.filter { owners.contains($0) }
        nicks = nicks.filter { owners.contains($0.key.owner) }
        vCards = vCards.filter { owners.contains($0.key.owner) }
        vCardFetches = vCardFetches.filter { owners.contains($0.owner) }
        vCardQueue = vCardQueue.filter { owners.contains($0.owner) }
        due = due.filter { owners.contains($0.key) }
        pendingGroups = pendingGroups.filter { owners.contains($0.key) }
        applyFilter()
    }

    func applyFilter() {
        let query = normalizedSearch
        var names: [BareJID: [String]] = [:]
        contacts = allContacts.reduce(into: [:]) { result, entry in
            let owner = entry.key
            let all = effectiveContacts(owner)
            names[owner] = ContactGroups.names(all)
            let items = all.filter { item in
                query.isEmpty
                    || item.jid.rawValue.lowercased().contains(query)
                    || displayName(for: item.jid, owner: owner).lowercased().contains(query)
            }
            if !items.isEmpty {
                result[entry.key] = items
            }
        }
        sections = contacts.mapValues(ContactGroups.sections)
        groupNames = names
    }

    var normalizedSearch: String {
        searchString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    func matchesSearch(_ jid: BareJID, owner: BareJID) -> Bool {
        normalizedSearch.isEmpty
            || jid.rawValue.lowercased().contains(normalizedSearch)
            || displayName(for: jid, owner: owner).lowercased().contains(normalizedSearch)
    }

    func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }

    func updateBlocking(_ list: [String], for owner: BareJID) {
        blockedJIDs[owner] = Set(list.compactMap { try? BareJID($0) })
    }
}

// MARK: - Roster groups
/// A group change sent for one contact, and the batch it went in.
struct PendingGroups: Equatable {
    let groups: [String]
    let batch: UInt64
}

extension ContactsListViewModel {
    /// How long a group change waits for the server's roster push before it
    /// is taken as refused (web's `ROSTER_CONFIRM_MS`). `roster item` is a
    /// notify: libtacky sends the roster set and reports nothing back, a
    /// refusal (a group the server keeps, a shared roster) included, so a
    /// change the roster never shows is the only sign of one.
    static let groupConfirmTimeout: Duration = .seconds(8)

    /// The account's contacts by group, as the search leaves them.
    func groupSections(for owner: BareJID) -> [ContactGroups.Section] {
        sections[owner] ?? []
    }

    /// Every group of the account, whatever the search, for the menus.
    func groupNames(for owner: BareJID) -> [String] {
        groupNames[owner] ?? []
    }

    /// Add to group…, Move to group…, Remove from group for some contacts.
    func changeGroups(_ change: ContactGroups.Change, owner: BareJID, jids: [BareJID]) async {
        let items = effectiveContacts(owner).filter { jids.contains($0.jid) }
        await send(ContactGroups.writes(change, items: items), owner: owner)
    }

    /// Rename group…: each of its contacts moved from the old name to the new one.
    func renameGroup(_ group: String, to name: String, owner: BareJID) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != group else { return }
        let members = ContactGroups.members(of: group, in: effectiveContacts(owner))
        await send(ContactGroups.writes(.rename(from: group, to: name), items: members), owner: owner)
    }

    /// Delete group…: each of its contacts without it; they stay in the roster.
    func deleteGroup(_ group: String, owner: BareJID) async {
        let members = ContactGroups.members(of: group, in: effectiveContacts(owner))
        await send(ContactGroups.writes(.remove(group), items: members), owner: owner)
    }
}

private extension ContactsListViewModel {
    /// The roster with the changes not seen in it yet.
    func effectiveContacts(_ owner: BareJID) -> [RosterContactSnapshot] {
        let pending = pendingGroups[owner] ?? [:]
        let items = allContacts[owner, default: []]
        guard !pending.isEmpty else { return items }
        return items.map { item in
            pending[item.jid].map { item.withGroups($0.groups) } ?? item
        }
    }

    func send(_ writes: [ContactGroups.Write], owner: BareJID) async {
        guard !writes.isEmpty else { return }
        groupBatch &+= 1
        let batch = groupBatch
        // Held before the frames go: a roster push landing while they are
        // sent confirms them, rather than finding nothing to confirm and
        // leaving the change to be called refused.
        for write in writes {
            pendingGroups[owner, default: [:]][write.jid] = PendingGroups(groups: write.groups, batch: batch)
        }
        applyFilter()
        let succeeded = await perform(owner: owner) { runtime in
            for write in writes {
                await runtime.api.rosterSetGroups(owner.rawValue, jid: write.jid.rawValue, groups: write.groups)
            }
        }
        guard succeeded else {
            // Not sent (offline, the backend gone): back to the roster, the error said by `perform`.
            pendingGroups[owner] = pendingGroups[owner]?.filter { $0.value.batch != batch }
            applyFilter()
            return
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.groupConfirmTimeout)
            self?.refuseGroups(batch: batch, owner: owner)
        }
    }

    /// The roster came: what it shows as asked (or no longer holds) is done.
    func confirmPendingGroups(for owner: BareJID) {
        guard let pending = pendingGroups[owner] else { return }
        let roster = Dictionary(allContacts[owner, default: []].map { ($0.jid, $0) }) { first, _ in first }
        pendingGroups[owner] = pending.filter { jid, change in
            guard let item = roster[jid] else { return false }
            return ContactGroups.normalized(item.groups) != change.groups
        }
    }

    /// A batch's changes still not in the roster: said once, and the list
    /// back to the roster as it stands.
    func refuseGroups(batch: UInt64, owner: BareJID) {
        let left = (pendingGroups[owner] ?? [:]).filter { $0.value.batch == batch }.map(\.key).sorted()
        guard let first = left.first else { return }
        for jid in left {
            pendingGroups[owner]?[jid] = nil
        }
        applyFilter()
        let message = left.count == 1
            ? String(
                localized: "Contacts.groups.refusedOne",
                defaultValue: "Your server did not accept the change for \(displayName(for: first, owner: owner))"
            )
            : String(
                localized: "Contacts.groups.refusedMany",
                defaultValue: "Your server did not accept the change for \(left.count) contacts."
            )
        changingPhase = .changingError(message)
    }
}
