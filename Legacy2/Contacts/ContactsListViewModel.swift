import another_xmpp
import SwiftUI

enum ContactsListScreenChangingPhase: Equatable {
    case idle
    case startChanging
    case changingError
}

@MainActor final class ContactsListViewModel: ObservableObject {
    @Published private(set) var contacts: [BareJID: [RosterItem]] = [:] // Visible
    @Published private(set) var changingPhase: ContactsListScreenChangingPhase = .idle
    @Published var searchString = "" {
        didSet {
            guard searchString != oldValue else { return }
            applyFilter()
        }
    }

    private let appEnv: AppEnvironment
    private var allContacts: [BareJID: [RosterItem]] = [:]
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
        applyFilter()

        // events
        eventsTask = Task {
            let events = await appEnv.clients.eventsStream()
            for await runtimeEvent in events {
                if case .roster(.changingFailed) = runtimeEvent.event {
                    changingPhase = .changingError
                    continue
                }
                guard case let .roster(.rosterUpdated(items)) = runtimeEvent.event else {
                    continue
                }
                changingPhase = .idle
                updateContacts(items: items, for: runtimeEvent.owner)
            }
        }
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

    private func updateContacts(items: [RosterItem], for owner: BareJID) {
        allContacts[owner] = items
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
