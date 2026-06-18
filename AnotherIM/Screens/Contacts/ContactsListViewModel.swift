import another_xmpp
import SwiftUI

@MainActor final class ContactsListViewModel: ObservableObject {
    @Published private(set) var contacts: [BareJID: [RosterItem]] = [:] // Visible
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
                guard case let .roster(.rosterUpdated(items)) = runtimeEvent.event else {
                    continue
                }
                updateContacts(items: items, for: runtimeEvent.owner)
            }
        }
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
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
