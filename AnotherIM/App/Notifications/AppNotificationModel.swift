import another_xmpp
import Foundation

@MainActor
final class AppNotificationModel {
    private let clients: ClientsRuntime
    private let presenter = LocalNotificationPresenter()
    private let wakeWindowSeconds: TimeInterval = 90
    private let maxCatchUpNotificationsPerWake = 3

    private var eventsTask: Task<Void, Never>?
    private var settings = AppNotificationSettingsSnapshot()
    private var shownMessages: Set<AppMessageNotificationKey> = []
    private var wakeScope: AppNotificationWakeScope?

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
        wakeScope = nil
    }

    func updateSettings(_ settings: AppNotificationSettingsSnapshot) {
        self.settings = settings
    }

    func beginPushWakeWindow() {
        let expiresAt = Date().addingTimeInterval(wakeWindowSeconds)

        if var wakeScope, wakeScope.isActive {
            wakeScope.expiresAt = expiresAt
            self.wakeScope = wakeScope
            return
        }

        wakeScope = AppNotificationWakeScope(
            expiresAt: expiresAt,
            catchUpShownCount: 0
        )
    }
}

private extension AppNotificationModel {
    func handle(_ runtimeEvent: ClientRuntimeEvent) async {
        guard case let .messages(event) = runtimeEvent.event else { return }

        switch event {
        case let .received(message):
            _ = await handleMessage(owner: runtimeEvent.owner, message: message)

        case let .catchUpLoaded(messages):
            await handleCatchUpMessages(owner: runtimeEvent.owner, messages: messages)

        default:
            break
        }
    }

    func handleCatchUpMessages(owner: BareJID, messages: [Message]) async {
        guard !messages.isEmpty else { return }
        guard hasActiveWakeScope() else { return }

        for message in messages {
            guard canShowCatchUpNotification() else { return }

            let didShow = await handleMessage(owner: owner, message: message)
            if didShow {
                markCatchUpNotificationShown()
            }
        }
    }

    func handleMessage(owner: BareJID, message: Message) async -> Bool {
        let key = AppMessageNotificationKey(owner: owner, messageId: message.id)
        guard !shownMessages.contains(key) else { return false }
        let filter = AppNotificationFilter(settings: settings)
        guard filter.shouldShow(owner: owner, message: message) else { return false }

        shownMessages.insert(key)
        await presenter.show(owner: owner, message: message)
        return true
    }

    func hasActiveWakeScope() -> Bool {
        guard let wakeScope else { return false }

        if wakeScope.isActive {
            return true
        }

        self.wakeScope = nil
        return false
    }

    func canShowCatchUpNotification() -> Bool {
        guard hasActiveWakeScope() else { return false }
        return (wakeScope?.catchUpShownCount ?? 0) < maxCatchUpNotificationsPerWake
    }

    func markCatchUpNotificationShown() {
        guard var wakeScope else { return }
        wakeScope.catchUpShownCount += 1
        self.wakeScope = wakeScope
    }
}

private struct AppNotificationWakeScope {
    var expiresAt: Date
    var catchUpShownCount: Int

    var isActive: Bool {
        Date() < expiresAt
    }
}
