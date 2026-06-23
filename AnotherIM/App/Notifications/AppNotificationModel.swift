import another_xmpp
import Foundation
import UserNotifications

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

    private func handle(_ runtimeEvent: ClientRuntimeEvent) async {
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

    private func handleMessage(owner: BareJID, message: Message) async {
        let key = AppMessageNotificationKey(owner: owner, messageId: message.id)
        guard !shownMessages.contains(key) else { return }
        let filter = AppNotificationFilter(settings: settings)
        guard filter.shouldShow(owner: owner, message: message) else { return }

        shownMessages.insert(key)
        await presenter.show(owner: owner, message: message)
    }
}

struct AppMessageNotificationKey: Hashable, Sendable {
    let owner: BareJID
    let messageId: String
}

struct AppNotificationDialogKey: Hashable, Sendable {
    let owner: BareJID
    let dialogId: BareJID
}

struct AppNotificationContactKey: Hashable, Sendable {
    let owner: BareJID
    let contact: BareJID
}

struct AppNotificationSettingsSnapshot: Sendable {
    var disabledAccounts: Set<BareJID> = []
    var mutedDialogs: Set<AppNotificationDialogKey> = []
    var mutedContacts: Set<AppNotificationContactKey> = []

    func isEnabled(owner: BareJID) -> Bool {
        !disabledAccounts.contains(owner)
    }

    func isEnabled(owner: BareJID, dialogId: BareJID) -> Bool {
        !mutedDialogs.contains(.init(owner: owner, dialogId: dialogId))
    }

    func isEnabled(owner: BareJID, contact: BareJID) -> Bool {
        !mutedContacts.contains(.init(owner: owner, contact: contact))
    }
}

struct AppNotificationFilter: Sendable {
    let settings: AppNotificationSettingsSnapshot

    func shouldShow(owner: BareJID, message: Message) -> Bool {
        guard message.direction == .incoming else { return false }
        guard message.retractedAt == nil else { return false }
        guard message.body?.isEmpty == false || message.attachment != nil else { return false }
        guard settings.isEnabled(owner: owner) else { return false }
        guard settings.isEnabled(owner: owner, dialogId: message.dialogId) else { return false }
        guard let sender = try? BareJID(message.senderId) else { return false }
        guard settings.isEnabled(owner: owner, contact: sender) else { return false }
        return true
    }
}

@MainActor
struct LocalNotificationPresenter {
    func show(owner: BareJID, message: Message) async {
        let content = UNMutableNotificationContent()
        content.title = message.dialogId.rawValue
        content.body = body(for: message)
        content.threadIdentifier = "message:\(owner.rawValue):\(message.dialogId.rawValue)"
        content.userInfo = [
            "owner": owner.rawValue,
            "dialogId": message.dialogId.rawValue,
            "messageId": message.id
        ]

        let request = UNNotificationRequest(
            identifier: "message:\(owner.rawValue):\(message.id)",
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(request)
    }

    private func body(for message: Message) -> String {
        if let body = message.body, !body.isEmpty {
            return body
        }
        if message.attachment != nil {
            return "Attachment"
        }
        return "New message"
    }
}
