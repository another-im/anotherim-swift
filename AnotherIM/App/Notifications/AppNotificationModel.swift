import another_xmpp
import Foundation

@MainActor
final class AppNotificationModel {
    private let clients: ClientsRuntime
    private let presenter = LocalNotificationPresenter()
    private var eventsTask: Task<Void, Never>?
    private var settings = AppNotificationSettingsSnapshot()
    private var shownMessages: Set<AppMessageNotificationKey> = []

    init(clients: ClientsRuntime) {
        self.clients = clients
    }

    func start() {
        guard eventsTask == nil else { return }
        eventsTask = Task { [weak self] in
            guard let self else { return }
            let events = await clients.eventsStream()

            for await event in events {
                await handle(event)
            }
        }
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
        shownMessages.removeAll()
    }

    func updateSettings(_ settings: AppNotificationSettingsSnapshot) {
        self.settings = settings
    }
}

private extension AppNotificationModel {
    func handle(_ runtimeEvent: ClientRuntimeEvent) async {
        guard case let .messages(event) = runtimeEvent.event else { return }

        switch event {
        case let .received(message):
            await handleMessage(owner: runtimeEvent.owner, message: message)

        case let .catchUpLoaded(messages):
            for message in messages {
                await handleMessage(owner: runtimeEvent.owner, message: message)
            }

        default:
            break
        }
    }

    func handleMessage(owner: BareJID, message: Message) async {
        let key = AppMessageNotificationKey(owner: owner, messageId: message.id)
        guard !shownMessages.contains(key) else { return }
        let filter = AppNotificationFilter(settings: settings)
        guard filter.shouldShow(owner: owner, message: message) else { return }

        shownMessages.insert(key)
        await presenter.show(owner: owner, message: message)
    }
}
