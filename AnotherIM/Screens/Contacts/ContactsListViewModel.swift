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
    @Published private(set) var avatars: [BareJID: [BareJID: AvatarSnapshot]] = [:]
    @Published private(set) var presences: [BareJID: [BareJID: PresenceContactSnapshot]] = [:]
    @Published private(set) var subscriptionRequests: [BareJID: Set<BareJID>] = [:]
    @Published private(set) var changingPhase: ContactsListScreenChangingPhase = .idle
    @Published var searchString = "" {
        didSet {
            guard searchString != oldValue else { return }
            applyFilter()
        }
    }

    private let appEnv: AppEnvironment
    private var allContacts: [BareJID: [RosterContactSnapshot]] = [:]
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
            try await loadInitialSnapshots()
        } catch {
            changingPhase = .changingError
            stop()
        }
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
    }

    func resetPhase() {
        changingPhase = .idle
    }
}

// MARK: - Subscriptions and contacts manipulating
extension ContactsListViewModel {
    func approveSubscription(owner: BareJID, jid: BareJID) async {
        await perform(owner: owner) { runtime, clientID in
            let operationID = try await runtime.approveSubscription(from: jid, account: owner)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
        subscriptionRequests[owner]?.remove(jid)
    }

    func rejectSubscription(owner: BareJID, jid: BareJID) async {
        await perform(owner: owner) { runtime, clientID in
            let operationID = try await runtime.rejectSubscription(from: jid, account: owner)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
        subscriptionRequests[owner]?.remove(jid)
    }

    func removeContact(owner: BareJID, item: RosterContactSnapshot) async {
        await perform(owner: owner) { runtime, clientID in
            let operationID = try await runtime.removeRosterItem(item.jid, account: owner)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
    }
}

// MARK: - Loading and handling
private extension ContactsListViewModel {
    func loadInitialSnapshots() async throws {
        let runtime = try appEnv.xmppRuntime()
        let accounts = try await appEnv.accounts().filter(\.enabled)

        for account in accounts {
            let owner = account.bareJID
            subscriptionRequests[owner] = Set(await runtime.pendingSubscriptionRequests(for: owner))
            if let snapshot = try? await runtime.rosterSnapshot(for: owner) {
                updateContacts(items: snapshot.items, for: owner)
                await refreshAvatars(for: snapshot.items, owner: owner, runtime: runtime)
            }
            if let snapshot = try? await runtime.presenceSnapshot(for: owner) {
                updatePresence(snapshot, for: owner)
            }
            _ = try? await runtime.fetchRoster(for: owner)
        }
    }

    func handle(_ event: XMPPEvent) async {
        guard let owner = event.account else { return }

        switch event.kind {
        case .rosterChanged(let snapshot):
            changingPhase = .idle
            updateContacts(items: snapshot.items, for: owner)
            if let runtime = try? appEnv.xmppRuntime() {
                await refreshAvatars(for: snapshot.items, owner: owner, runtime: runtime)
            }

        case .presenceChanged(let snapshot):
            updatePresence(snapshot, for: owner)

        case .avatarChanged(let jid, let avatar):
            if let avatar {
                avatars[owner, default: [:]][jid] = avatar
            } else {
                avatars[owner]?[jid] = nil
            }

        case .subscriptionRequest(let jid):
            subscriptionRequests[owner, default: []].insert(jid)

        case .subscriptionApproved(let jid), .subscriptionRemoved(let jid):
            subscriptionRequests[owner]?.remove(jid)

        case .error:
            if changingPhase == .startChanging {
                changingPhase = .changingError
            }

        default:
            break
        }
    }

    func updatePresence(_ snapshot: PresenceRosterSnapshot, for owner: BareJID) {
        presences[owner] = Dictionary(uniqueKeysWithValues: snapshot.contacts.map { ($0.jid, $0) })
    }

    func updateContacts(items: [RosterContactSnapshot], for owner: BareJID) {
        allContacts[owner] = items.sorted()
        applyFilter()
    }

    private func perform(owner: BareJID, operation: (XMPPRuntime, XMPPClientID) async throws -> Void) async {
        guard changingPhase == .idle else { return }
        changingPhase = .startChanging

        do {
            let runtime = try appEnv.xmppRuntime()
            guard let clientID = await runtime.clientID(for: owner) else {
                throw XMPPError.from(code: AXC_ERROR_NOT_FOUND)
            }
            try await operation(runtime, clientID)
            changingPhase = .idle
        } catch {
            changingPhase = .changingError
        }
    }

    private func refreshAvatars(for items: [RosterContactSnapshot], owner: BareJID, runtime: XMPPRuntime) async {
        var values = avatars[owner] ?? [:]
        let currentJIDs = Set(items.map(\.jid))
        values = values.filter { currentJIDs.contains($0.key) }

        for item in items {
            if let avatar = try? await runtime.avatarSnapshot(for: item.jid, account: owner) {
                values[item.jid] = avatar
            } else {
                values.removeValue(forKey: item.jid)
            }
        }
        avatars[owner] = values
    }

    private func applyFilter() {
        let query = searchString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard !query.isEmpty else {
            contacts = allContacts
            return
        }

        contacts = allContacts.reduce(into: [:]) { result, entry in
            let items = entry.value.filter { item in
                item.jid.rawValue.lowercased().contains(query)
                    || item.name?.lowercased().contains(query) == true
            }
            if !items.isEmpty {
                result[entry.key] = items
            }
        }
    }
}
