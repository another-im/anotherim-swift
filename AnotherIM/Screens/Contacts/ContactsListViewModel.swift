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
/// `action == "clear"`. Subscription requests are only ever heard: the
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

    private let appEnv: AppEnvironment
    private var allContacts: [BareJID: [RosterContactSnapshot]] = [:]
    private var enabledOwners: Set<BareJID> = []
    private var nicks: [ContactKey: String] = [:]
    private var vCards: [ContactKey: VCardSnapshot] = [:]
    private var vCardFetches: Set<ContactKey> = []
    private var eventsTask: Task<Void, Never>?
    private var refreshing = false
    private var refreshRequested = false
    private var accountScopeGeneration: UInt64 = 0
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
                eventsTask = Task { @MainActor [weak self] in
                    for await event in events {
                        guard !Task.isCancelled, let self else { return }
                        await self.handle(event, runtime: runtime)
                    }
                }
            } catch {
                hasLoaded = true
                changingPhase = .changingError(XMPPError.from(error).message)
                return
            }
        }

        await refresh()
    }

    /// The tab was left: its events stop until `activate`, which reads
    /// everything again.
    func deactivate() {
        eventsTask?.cancel()
        eventsTask = nil
    }

    func accountsDidChange() async {
        accountScopeGeneration &+= 1
        await refresh()
    }

    /// Re-read everything from the backend's cache.
    func refresh() async {
        guard !refreshing else {
            refreshRequested = true
            return
        }

        repeat {
            refreshRequested = false
            refreshing = true

            do {
                try await loadSnapshots()
                hasLoaded = true
            } catch is CancellationError {
                refreshing = false
                return
            } catch {
                hasLoaded = true
                changingPhase = .changingError(XMPPError.from(error).message)
            }

            refreshing = false
        } while refreshRequested && !Task.isCancelled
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
    func loadSnapshots() async throws {
        let runtime = try appEnv.xmppRuntime()
        let accounts = try await appEnv.accounts().filter(\.enabled)
        let owners = Set(accounts.map(\.bareJID))
        accountScopeGeneration &+= 1
        let generation = accountScopeGeneration
        enabledOwners = owners
        pruneOwners(keeping: owners)

        for account in accounts {
            try Task.checkCancellation()
            let owner = account.bareJID
            try await loadRoster(for: owner, runtime: runtime, generation: generation)
            await loadSubscriptionRequests(for: owner, runtime: runtime, generation: generation)
            hasLoaded = true
            await loadBlocking(for: owner, runtime: runtime, generation: generation)
            await refreshAllPresences(for: owner, runtime: runtime, generation: generation)
            await refreshDisplayNames(for: owner, runtime: runtime, generation: generation)
        }
    }

    /// Everything of one account again, as on a fresh `ready`.
    func reloadOwner(_ owner: BareJID, runtime: XMPPRuntime) async {
        let generation = accountScopeGeneration
        try? await loadRoster(for: owner, runtime: runtime, generation: generation)
        await loadBlocking(for: owner, runtime: runtime, generation: generation)
        await refreshAllPresences(for: owner, runtime: runtime, generation: generation)
        await refreshDisplayNames(for: owner, runtime: runtime, generation: generation)
    }

    func loadRoster(for owner: BareJID, runtime: XMPPRuntime, generation: UInt64) async throws {
        let rows = try await runtime.api.rosterGet(owner.rawValue)
        guard isCurrent(generation, owner: owner) else { return }
        let items = RosterSnapshot(rows).items.filter { $0.jid != owner }
        updateContacts(items: items, for: owner)
        // Approved elsewhere (another device): they see our presence now.
        for item in items where item.subscription == .from || item.subscription == .both {
            if subscriptionRequests[owner]?.remove(item.jid) != nil {
                await runtime.forgetSubscriptionRequest(item.jid, account: owner)
            }
        }
    }

    /// The runtime's list replaces ours: every event this screen heard went
    /// through it first, and `loadRoster` has dropped the ones approved elsewhere.
    func loadSubscriptionRequests(for owner: BareJID, runtime: XMPPRuntime, generation: UInt64) async {
        let requests = await runtime.subscriptionRequests(for: owner)
        guard isCurrent(generation, owner: owner) else { return }
        subscriptionRequests[owner] = Set(requests.keys)
        for (jid, nick) in requests {
            let key = ContactKey(owner: owner, jid: jid)
            if nicks[key] == nil, let nick = normalized(nick) {
                nicks[key] = nick
            }
        }
    }

    func loadBlocking(for owner: BareJID, runtime: XMPPRuntime, generation: UInt64) async {
        let supported = (try? await runtime.api.blockingSupported(owner.rawValue)) ?? false
        guard isCurrent(generation, owner: owner) else { return }
        if supported {
            blockingSupported.insert(owner)
            if let list = try? await runtime.api.blockingList(owner.rawValue), isCurrent(generation, owner: owner) {
                updateBlocking(list, for: owner)
            }
        } else {
            blockingSupported.remove(owner)
            blockedJIDs[owner] = []
        }
    }

    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        guard let owner = event.account, enabledOwners.contains(owner) else { return }
        let generation = accountScopeGeneration

        switch event.kind {
        case .connectionState(.ready):
            await reloadOwner(owner, runtime: runtime)

        case .rosterChanged:
            try? await loadRoster(for: owner, runtime: runtime, generation: generation)
            hasLoaded = true
            await refreshDisplayNames(for: owner, runtime: runtime, generation: generation)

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
                await refreshDisplayNames(for: owner, runtime: runtime, generation: generation)

            case "unsubscribe", "unsubscribed":
                subscriptionRequests[owner]?.remove(jid)

            default:
                break
            }

        case .presenceChanged(let jidText):
            if event.raw.args["action"].stringValue == "clear" {
                presences[owner] = [:]
            } else if jidText.isEmpty {
                await refreshAllPresences(for: owner, runtime: runtime, generation: generation)
            } else if let jid = try? BareJID(Self.bare(jidText)), jid != owner {
                await refreshPresence(of: jid, for: owner, runtime: runtime, generation: generation)
            }

        case .nickChanged(let jidText):
            guard let jid = try? BareJID(jidText), jid != owner else { return }
            let nick = try? await runtime.api.nickGet(owner.rawValue, jid: jid.rawValue)
            guard isCurrent(generation, owner: owner) else { return }
            nicks[ContactKey(owner: owner, jid: jid)] = normalized(nick) ?? ""
            recomputeDisplayNames(for: owner)

        case .vcardUpdate:
            let jidText = event.raw.jid
            if let jid = try? BareJID(jidText), jid != owner {
                vCardFetches.remove(ContactKey(owner: owner, jid: jid))
            } else {
                vCardFetches = vCardFetches.filter { $0.owner != owner }
            }
            await refreshDisplayNames(for: owner, runtime: runtime, generation: generation)

        case .blockingChanged(let list):
            blockingSupported.insert(owner)
            updateBlocking(list, for: owner)

        case .backendError(let message):
            let module = event.raw.args["module"].stringValue
            if module == "roster" || module == "blocking" {
                changingPhase = .changingError(message)
            }

        default:
            break
        }
    }

    // MARK: Presence

    func refreshAllPresences(for owner: BareJID, runtime: XMPPRuntime, generation: UInt64) async {
        var values: [BareJID: PresenceContactSnapshot] = [:]
        for item in allContacts[owner, default: []] {
            guard !Task.isCancelled, isCurrent(generation, owner: owner) else { return }
            if let snapshot = await readPresence(of: item.jid, for: owner, runtime: runtime) {
                values[item.jid] = snapshot
            }
        }
        guard isCurrent(generation, owner: owner) else { return }
        presences[owner] = values
    }

    func refreshPresence(of jid: BareJID, for owner: BareJID, runtime: XMPPRuntime, generation: UInt64) async {
        let snapshot = await readPresence(of: jid, for: owner, runtime: runtime)
        guard isCurrent(generation, owner: owner) else { return }
        presences[owner, default: [:]][jid] = snapshot
    }

    /// `presence get` (the best resource, or the offline shape) and, when
    /// online, `presence resources`.
    func readPresence(of jid: BareJID, for owner: BareJID, runtime: XMPPRuntime) async -> PresenceContactSnapshot? {
        guard let best = try? await runtime.api.presenceGet(owner.rawValue, jid: jid.rawValue) else { return nil }
        guard best.isOnline else { return PresenceContactSnapshot.offline(jid) }
        let resources = (try? await runtime.api.presenceResources(owner.rawValue, jid: jid.rawValue)) ?? [:]
        return Self.makePresence(jid: jid, best: best, resources: resources)
    }

    /// `presence resources` keys by resource name, not full JID.
    static func makePresence(jid: BareJID, best: TackyPresence, resources: [String: TackyPresence]) -> PresenceContactSnapshot {
        var list = resources
            .filter { $0.value.isOnline }
            .map { resource, presence in
                PresenceResourceSnapshot(
                    fullJID: resource.isEmpty ? jid.rawValue : "\(jid.rawValue)/\(resource)",
                    resource: resource,
                    show: PresenceShow(wire: presence.show),
                    status: presence.status.isEmpty ? nil : presence.status,
                    priority: presence.priority
                )
            }
            .sorted { $0.priority > $1.priority }
        if list.isEmpty {
            list = [PresenceResourceSnapshot(
                fullJID: jid.rawValue,
                resource: "",
                show: PresenceShow(wire: best.show),
                status: best.status.isEmpty ? nil : best.status,
                priority: best.priority
            )]
        }
        return PresenceContactSnapshot(
            jid: jid,
            selectedFullJID: list.first?.fullJID,
            show: PresenceShow(wire: best.show),
            status: best.status.isEmpty ? nil : best.status,
            priority: best.priority,
            resources: list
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

    /// Roster name first; otherwise `nick get`, then the public vCard once
    /// per contact; the rest fall back to the localpart in `displayName`.
    func refreshDisplayNames(for owner: BareJID, runtime: XMPPRuntime, generation: UInt64) async {
        let jids = Set(allContacts[owner, default: []].map(\.jid))
            .union(subscriptionRequests[owner, default: []])
            .subtracting([owner])
        let rosterNames = Dictionary(uniqueKeysWithValues: allContacts[owner, default: []].compactMap { item in
            normalized(item.name).map { (item.jid, $0) }
        })

        for jid in jids.sorted() {
            guard !Task.isCancelled, isCurrent(generation, owner: owner) else { return }
            guard rosterNames[jid] == nil else { continue }
            let key = ContactKey(owner: owner, jid: jid)
            if nicks[key] == nil {
                let nick = try? await runtime.api.nickGet(owner.rawValue, jid: jid.rawValue)
                guard isCurrent(generation, owner: owner) else { return }
                nicks[key] = normalized(nick) ?? ""
            }
            if nicks[key]?.isEmpty == true, vCardFetches.insert(key).inserted {
                if let info = try? await runtime.api.vcardFetch(owner.rawValue, jid: jid.rawValue) {
                    guard isCurrent(generation, owner: owner) else { return }
                    vCards[key] = VCardSnapshot(jid: jid, info)
                } else {
                    vCardFetches.remove(key)
                }
            }
        }

        guard isCurrent(generation, owner: owner) else { return }
        recomputeDisplayNames(for: owner)
    }

    func recomputeDisplayNames(for owner: BareJID) {
        let jids = Set(allContacts[owner, default: []].map(\.jid))
            .union(subscriptionRequests[owner, default: []])
            .subtracting([owner])
        var values: [BareJID: String] = [:]
        for jid in jids {
            if let name = knownName(for: jid, owner: owner) {
                values[jid] = name
            }
        }
        displayNames[owner] = values
        applyFilter()
    }

    func knownName(for jid: BareJID, owner: BareJID) -> String? {
        let key = ContactKey(owner: owner, jid: jid)
        let rosterName = allContacts[owner, default: []].first(where: { $0.jid == jid })?.name
        return normalized(rosterName)
            ?? normalized(nicks[key])
            ?? normalized(vCards[key]?.fullName)
            ?? normalized(vCards[key]?.nickname)
    }

    // MARK: Writes

    /// Send a write for one account. The frames are notifies; what can fail
    /// here is the backend being gone or the account offline.
    @discardableResult
    func perform(owner: BareJID, operation: (XMPPRuntime) async throws -> Void) async -> Bool {
        guard enabledOwners.contains(owner) else { return false }
        let generation = accountScopeGeneration

        do {
            let runtime = try appEnv.xmppRuntime()
            guard await runtime.state(for: owner).permitsOnlineActions else {
                throw XMPPError.offline
            }
            try await operation(runtime)
            return isCurrent(generation, owner: owner)
        } catch {
            if isCurrent(generation, owner: owner) {
                changingPhase = .changingError(XMPPError.from(error).message)
            }
            return false
        }
    }

    // MARK: Bookkeeping

    func isCurrent(_ generation: UInt64, owner: BareJID) -> Bool {
        generation == accountScopeGeneration && enabledOwners.contains(owner)
    }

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
