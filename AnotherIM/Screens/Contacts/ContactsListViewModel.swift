import another_xmpp
import Collections
import SwiftUI

enum ContactsListScreenChangingPhase: Equatable {
    case idle
    case startChanging
    case changingError
}

@MainActor final class ContactsListViewModel: ObservableObject {
    @Published private(set) var contacts: OrderedDictionary<BareJID, [RosterItem]> = [:] // Visible
    @Published private(set) var avatars: [BareJID: [BareJID: AvatarImage]] = [:]
    @Published private(set) var changingPhase: ContactsListScreenChangingPhase = .idle
    @Published var searchString = "" {
        didSet {
            guard searchString != oldValue else { return }
            applyFilter()
        }
    }

    private let appEnv: AppEnvironment
    private var allContacts: OrderedDictionary<BareJID, [RosterItem]> = [:]
    private var avatarRefreshOwners: Set<BareJID> = []
    private var eventsTask: Task<Void, Never>?

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    deinit {
        eventsTask?.cancel()
    }

    func start() async {
        guard eventsTask == nil else { return }

        // pre-load
        allContacts = await appEnv.clients.rosterSnapshots()
        avatars = await appEnv.clients.avatarSnapshots()
        applyFilter()

        // events
        let events = await appEnv.clients.eventsStream()
        eventsTask = Task {
            for await runtimeEvent in events {
                if case .roster(.changingFailed) = runtimeEvent.event {
                    changingPhase = .changingError
                    continue
                }

                switch runtimeEvent.event {
                case .connection(.online):
                    await refreshRosterAvatar(for: runtimeEvent.owner)

                case let .roster(.rosterUpdated(items)):
                    changingPhase = .idle
                    updateContacts(items: items, for: runtimeEvent.owner)

                case let .avatars(.imageUpdated(image)):
                    avatars[runtimeEvent.owner, default: [:]][image.jid] = image

                case let .avatars(.avatarRemoved(jid)):
                    avatars[runtimeEvent.owner]?[jid] = nil

                default:
                    break
                }
            }
        }

        await refreshOnlineRosterAvatars()
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
    }

    func resetPhase() {
        changingPhase = .idle
    }

    func removeContact(owner: BareJID, item: RosterItem) async {
        changingPhase = .startChanging
        await Task.yield()

        let clients = appEnv.clients
        let jid = item.jid

        do {
            try await clients.send(.init(owner: owner, action: .roster(.removeItem(jid))))
        } catch {
            changingPhase = .changingError
        }
    }

    private func refreshOnlineRosterAvatars() async {
        let owners = await appEnv.clients.onlineOwners()
        for owner in owners {
            await refreshRosterAvatar(for: owner)
        }
    }

    private func refreshRosterAvatar(for owner: BareJID) async {
        guard !avatarRefreshOwners.contains(owner) else {
            return
        }

        avatarRefreshOwners.insert(owner)
        try? await appEnv.clients.sendIfOnline(.init(
            owner: owner,
            action: .avatars(.refreshRoster)
        ))
    }

    private func updateContacts(items: [RosterItem], for owner: BareJID) {
        allContacts[owner] = items.sorted()
        applyFilter()
    }

    private func applyFilter() {
        let query = searchString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard !query.isEmpty else {
            contacts = allContacts
            return
        }

        contacts = allContacts
            .mapValues { items in
                items.filter { item in
                    item.jid.rawValue.lowercased().contains(query) || item.name?.lowercased().contains(query) == true
                }
            }
            .filter { _, items in
                !items.isEmpty
            }
    }
}
