import another_xmpp
import UserNotifications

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
