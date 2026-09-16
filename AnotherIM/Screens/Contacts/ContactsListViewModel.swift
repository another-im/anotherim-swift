import AnotherXMPPC
import Foundation
import SwiftUI

enum ContactsListScreenChangingPhase: Equatable {
    case idle
    case startChanging
    case changingError
}

// MARK: - Model
@MainActor
final class ContactsListViewModel: ObservableObject {
    @Published private(set) var contacts: [BareJID: [RosterContactSnapshot]] = [:]
    @Published private(set) var displayNames: [BareJID: [BareJID: String]] = [:]
    @Published private(set) var presences: [BareJID: [BareJID: PresenceContactSnapshot]] = [:]
    @Published private(set) var subscriptionRequests: [BareJID: Set<BareJID>] = [:]
    @Published private(set) var changingPhase: ContactsListScreenChangingPhase = .idle
    @Published private(set) var hasLoaded = false
    @Published var searchString = "" {
        didSet {
            guard searchString != oldValue else { return }
            applyFilter()
        }
    }

    private let appEnv: AppEnvironment
    private var allContacts: [BareJID: [RosterContactSnapshot]] = [:]
    private var blockedJIDs: [BareJID: Set<BareJID>] = [:]
    private var enabledOwners: Set<BareJID> = []
    private var eventsTask: Task<Void, Never>?
    private var refreshing = false
    private var refreshRequested = false
    private var accountScopeGeneration: UInt64 = 0
    private var changingOwner: BareJID?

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
                let events = await runtime.events()
                eventsTask = Task { [weak self] in
                    for await event in events {
                        guard !Task.isCancelled else { return }
                        await self?.handle(event, runtime: runtime)
                    }
                }
            } catch {
                hasLoaded = true
                changingPhase = .changingError
                return
            }
        }

        await refresh()
    }

    func accountsDidChange() async {
        accountScopeGeneration &+= 1
        await refresh()
    }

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
                changingPhase = .changingError
            }

            refreshing = false
        } while refreshRequested && !Task.isCancelled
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

    func requestOnlyJIDs(for owner: BareJID) -> [BareJID] {
        let rosterJIDs = Set(allContacts[owner, default: []].map(\.jid))
        return subscriptionRequests[owner, default: []]
            .filter {
                $0 != owner
                    && !isBlocked($0, owner: owner)
                    && !rosterJIDs.contains($0)
                    && matchesSearch($0, owner: owner)
            }
            .sorted()
    }

    func resetPhase() {
        changingPhase = .idle
    }
}

// MARK: - Subscriptions and contacts manipulating
extension ContactsListViewModel {
    func requestSubscription(owner: BareJID, jid: BareJID) async {
        _ = await perform(owner: owner) { runtime, clientID in
            let operationID = try await runtime.subscribe(to: jid, account: owner)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
    }

    func unsubscribe(owner: BareJID, jid: BareJID) async {
        _ = await perform(owner: owner) { runtime, clientID in
            let operationID = try await runtime.unsubscribe(from: jid, account: owner)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
    }

    func approveSubscription(owner: BareJID, jid: BareJID) async {
        let succeeded = await perform(owner: owner) { runtime, clientID in
            let operationID = try await runtime.approveSubscription(from: jid, account: owner)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
            await runtime.resolvePendingSubscriptionRequest(jid, account: owner)
        }
        if succeeded {
            subscriptionRequests[owner]?.remove(jid)
        }
    }

    func rejectSubscription(owner: BareJID, jid: BareJID) async {
        let succeeded = await perform(owner: owner) { runtime, clientID in
            let operationID = try await runtime.rejectSubscription(from: jid, account: owner)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
            await runtime.resolvePendingSubscriptionRequest(jid, account: owner)
        }
        if succeeded {
            subscriptionRequests[owner]?.remove(jid)
        }
    }

    func removeContact(owner: BareJID, item: RosterContactSnapshot) async {
        _ = await perform(owner: owner) { runtime, clientID in
            let operationID = try await runtime.removeRosterItem(item.jid, account: owner)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
    }

    func block(owner: BareJID, jid: BareJID) async {
        guard jid != owner else { return }
        _ = await perform(owner: owner) { runtime, clientID in
            let operationID = try await runtime.block([jid.rawValue], account: owner)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
    }

    func applyUnsubscribe(owner: BareJID, jid: BareJID) {
        presences[owner]?[jid] = nil

        guard
            var items = allContacts[owner],
            let index = items.firstIndex(where: { $0.jid == jid })
        else {
            return
        }

        let item = items[index]
        let subscription: RosterSubscription

        switch item.subscription {
        case .to:
            subscription = .none

        case .both:
            subscription = .from

        default:
            subscription = item.subscription
        }

        items[index] = RosterContactSnapshot(
            jid: item.jid,
            name: item.name,
            subscription: subscription,
            ask: .none,
            approved: item.approved,
            groups: item.groups
        )

        allContacts[owner] = items
        applyFilter()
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
            if let snapshot = try? await runtime.blockingSnapshot(for: owner) {
                guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
                updateBlocking(snapshot, for: owner)
            }
            let pendingRequests = Set(await runtime.pendingSubscriptionRequests(for: owner))
                .subtracting([owner])
            guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
            subscriptionRequests[owner] = pendingRequests

            if let snapshot = try? await runtime.rosterSnapshot(for: owner) {
                guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
                let items = snapshot.items.filter { $0.jid != owner }
                updateContacts(items: items, for: owner)
            }
            if let snapshot = try? await runtime.presenceSnapshot(for: owner) {
                guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
                updatePresence(snapshot, for: owner)
            }
            await refreshDisplayNames(for: owner, runtime: runtime, generation: generation)
        }
    }

    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        guard let owner = event.account, enabledOwners.contains(owner) else { return }

        switch event.kind {
        case .rosterChanged(let snapshot):
            hasLoaded = true
            let items = snapshot.items.filter { $0.jid != owner }
            updateContacts(items: items, for: owner)
            await refreshDisplayNames(for: owner, runtime: runtime, generation: accountScopeGeneration)

        case .presenceChanged(let snapshot):
            updatePresence(snapshot, for: owner)

        case .subscriptionRequest(let jid):
            guard jid != owner else { return }
            subscriptionRequests[owner, default: []].insert(jid)
            await refreshDisplayNames(for: owner, runtime: runtime, generation: accountScopeGeneration)

        case .subscriptionApproved(let jid), .subscriptionRemoved(let jid):
            subscriptionRequests[owner]?.remove(jid)
            await refreshDisplayNames(for: owner, runtime: runtime, generation: accountScopeGeneration)

        case .nickChanged, .vCardChanged:
            await refreshDisplayNames(for: owner, runtime: runtime, generation: accountScopeGeneration)

        case .blockingChanged:
            if let snapshot = try? await runtime.blockingSnapshot(for: owner) {
                updateBlocking(snapshot, for: owner)
            }

        case .error:
            if changingPhase == .startChanging, changingOwner == owner {
                if await isAccountEnabled(owner) {
                    changingPhase = .changingError
                } else {
                    changingOwner = nil
                    changingPhase = .idle
                }
            }

        default:
            break
        }
    }

    func updatePresence(_ snapshot: PresenceRosterSnapshot, for owner: BareJID) {
        presences[owner] = Dictionary(uniqueKeysWithValues: snapshot.contacts.compactMap { contact in
            contact.jid == owner ? nil : (contact.jid, contact)
        })
    }

    func updateContacts(items: [RosterContactSnapshot], for owner: BareJID) {
        allContacts[owner] = items.sorted()
        applyFilter()
    }

    func refreshDisplayNames(for owner: BareJID, runtime: XMPPRuntime, generation: UInt64) async {
        let currentJIDs = Set(allContacts[owner, default: []].map(\.jid))
            .union(subscriptionRequests[owner, default: []])
            .subtracting([owner])
        let rosterNames = Dictionary(uniqueKeysWithValues: allContacts[owner, default: []].compactMap { item in
            normalized(item.name).map { (item.jid, $0) }
        })
        var values: [BareJID: String] = [:]

        for jid in currentJIDs {
            guard
                !Task.isCancelled,
                generation == accountScopeGeneration,
                enabledOwners.contains(owner)
            else {
                return
            }
            if let rosterName = rosterNames[jid] {
                values[jid] = rosterName
                continue
            }
            let nick = try? await runtime.nickSnapshot(for: jid, account: owner)
            if let nickname = normalized(nick?.value) {
                values[jid] = nickname
                continue
            }
            let vCard = try? await runtime.vCardSnapshot(for: jid, account: owner)
            values[jid] = normalized(vCard?.fullName)
                ?? normalized(vCard?.nickname)
                ?? jid.localpart
                ?? jid.rawValue
        }

        guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
        displayNames[owner] = values
        applyFilter()
    }

    func perform(
        owner: BareJID,
        operation: (XMPPRuntime, XMPPClientID) async throws -> Void
    ) async -> Bool {
        guard changingPhase == .idle, enabledOwners.contains(owner) else { return false }
        let generation = accountScopeGeneration
        changingOwner = owner
        changingPhase = .startChanging

        do {
            let runtime = try appEnv.xmppRuntime()
            guard let clientID = await runtime.clientID(for: owner) else {
                throw XMPPError.from(code: AXC_STATUS_NOT_FOUND)
            }
            try await operation(runtime, clientID)
            changingOwner = nil
            changingPhase = .idle
            return generation == accountScopeGeneration && enabledOwners.contains(owner)
        } catch {
            changingOwner = nil
            if
                generation == accountScopeGeneration,
                enabledOwners.contains(owner),
                await isAccountEnabled(owner)
            {
                changingPhase = .changingError
            } else {
                changingPhase = .idle
            }
            return false
        }
    }

    func pruneOwners(keeping owners: Set<BareJID>) {
        allContacts = allContacts.filter { owners.contains($0.key) }
        contacts = contacts.filter { owners.contains($0.key) }
        displayNames = displayNames.filter { owners.contains($0.key) }
        presences = presences.filter { owners.contains($0.key) }
        subscriptionRequests = subscriptionRequests.filter { owners.contains($0.key) }
        blockedJIDs = blockedJIDs.filter { owners.contains($0.key) }

        if let changingOwner, !owners.contains(changingOwner) {
            self.changingOwner = nil
            changingPhase = .idle
        }
        applyFilter()
    }

    func isAccountEnabled(_ owner: BareJID) async -> Bool {
        guard let accounts = try? await appEnv.accounts() else { return false }
        return accounts.contains { $0.bareJID == owner && $0.enabled }
    }

    func applyFilter() {
        let query = normalizedSearch
        contacts = allContacts.reduce(into: [:]) { result, entry in
            let owner = entry.key
            let items = entry.value.filter { item in
                guard !isBlocked(item.jid, owner: owner) else { return false }
                return query.isEmpty
                    || item.jid.rawValue.lowercased().contains(query)
                    || displayName(for: item.jid, owner: owner).lowercased().contains(query)
            }
            if !items.isEmpty {
                result[entry.key] = items
            }
        }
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

    func updateBlocking(_ snapshot: BlockingSnapshot, for owner: BareJID) {
        blockedJIDs[owner] = Set(snapshot.jids.compactMap { try? BareJID($0) })
        applyFilter()
    }

    func isBlocked(_ jid: BareJID, owner: BareJID) -> Bool {
        jid != owner && blockedJIDs[owner, default: []].contains(jid)
    }
}
