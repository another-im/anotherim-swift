import another_xmpp
import Collections
import SwiftUI

@MainActor final class ChatsListViewModel: ObservableObject {
    @Published private(set) var chats: OrderedDictionary<BareJID, [ChatSummary]> = [:]
    @Published var searchString = "" {
        didSet {
            guard searchString != oldValue else { return }
            applyFilter()
        }
    }

    private let appEnv: AppEnvironment
    private var allChats: OrderedDictionary<BareJID, [ChatSummary]> = [:]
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

    private func updateChats(chats: OrderedDictionary<BareJID, [ChatSummary]>) {
        allChats = chats
        applyFilter()
    }

    private func applyFilter() {
        let query = searchString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard !query.isEmpty else {
            chats = allChats
            return
        }

        chats = allChats
            .mapValues { chats in
                chats.filter { chat in
                    (chat.rawTitle).lowercased().contains(query)
                }
            }
            .filter { _, items in
                !items.isEmpty
            }
    }

    // swiftlint:disable indentation_width
    private func shouldReloadChats(for event: ClientEvent) -> Bool {
        switch event {
        case .messages(.queued),
             .messages(.received),
             .messages(.updated),
             .messages(.pageLoaded),
             .messages(.historyExtended),
             .messages(.catchUpLoaded):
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
