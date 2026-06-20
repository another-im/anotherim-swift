import another_xmpp
import SwiftUI

enum AddContactPhase {
    case idle
}

@MainActor final class AddContactViewModel: ObservableObject {
    @Published private(set) var addPhase: ContactsListScreenChangingPhase = .idle

    private let appEnv: AppEnvironment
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
        // allContacts = await appEnv.clients.rosterSnapshots()
        // applyFilter()

        // events
        eventsTask = Task {
            // let events = await appEnv.clients.eventsStream()
            // for await runtimeEvent in events {
            //     if case .roster(.changingFailed) = runtimeEvent.event {
            //         changingPhase = .changingError
            //         continue
            //     }
            //     guard case let .roster(.rosterUpdated(items)) = runtimeEvent.event else {
            //         continue
            //     }
            //     changingPhase = .idle
            //     updateContacts(items: items, for: runtimeEvent.owner)
            // }
        }
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
    }
}
