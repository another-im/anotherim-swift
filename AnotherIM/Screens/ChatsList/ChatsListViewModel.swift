import another_xmpp
import Collections
import SwiftUI

@MainActor final class ChatsListViewModel: ObservableObject {
    @Published private(set) var chats: OrderedDictionary<BareJID, [ChatSummary]> = [:]
    @Published private(set) var avatars: [BareJID: [BareJID: AvatarImage]] = [:]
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
        avatars = await appEnv.clients.avatarSnapshots()
        applyFilter()

        let events = await appEnv.clients.eventsStream()
        eventsTask = Task {
            for await runtimeEvent in events {
                switch runtimeEvent.event {
                case let .avatars(.imageUpdated(image)):
                    avatars[runtimeEvent.owner, default: [:]][image.jid] = image

                case let .avatars(.avatarRemoved(jid)):
                    avatars[runtimeEvent.owner]?[jid] = nil

                default:
                    guard shouldReloadChats(for: runtimeEvent.event) else {
                        continue
                    }

                    let chats = await appEnv.clients.chatsSnapshots()
                    updateChats(chats: chats)
                }
            }
        }

        await refreshRosterAvatars()
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
    }

    private func refreshRosterAvatars() async {
        let owners = await appEnv.clients.activeOwners()

        for owner in owners {
            try? await appEnv.clients.send(.init(owner: owner, action: .avatars(.refreshRoster)))
        }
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
