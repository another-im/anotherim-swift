import another_xmpp
import SwiftUI

@MainActor final class ChatsListViewModel: ObservableObject {
    @Published private(set) var chats: [BareJID: [ChatSummary]] = [:]

    private let appEnv: AppEnvironment
    private var allChats: [BareJID: [ChatSummary]] = [:]
    private var eventsTask: Task<Void, Never>?

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    deinit {
        eventsTask?.cancel()
    }

    func start() async {
        guard eventsTask == nil else { return }

        allChats = await appEnv.clients.chatsSnapshots()
        applyFilter()

        eventsTask = Task {
            let events = await appEnv.clients.eventsStream()

            for await runtimeEvent in events {
                guard shouldReloadChats(for: runtimeEvent.event) else {
                    continue
                }

                let chats = await appEnv.clients.chatsSnapshots()
                updateChats(chats: chats)
            }
        }
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
    }

    private func updateChats(chats: [BareJID: [ChatSummary]]) {
        allChats = chats
        applyFilter()
    }

    // TODO: no search/filtering here yet
    private func applyFilter() {
        chats = allChats
    }

    // swiftlint:disable indentation_width
    private func shouldReloadChats(for event: ClientEvent) -> Bool {
        switch event {
        case .messages(.queued),
             .messages(.received),
             .messages(.updated),
             .messages(.historyExtended):
            true

        case .roster(.rosterUpdated),
             .roster(.itemUpdated),
             .roster(.itemRemoved):
            true

        case .connection(.online):
            true

        default:
            false
        }
    }
    // swiftlint:enable indentation_width
}
