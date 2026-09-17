import UserNotifications

final class NotificationService: UNNotificationServiceExtension {
    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        guard
            let envelope = request.content.userInfo["fpushEncrypted"] as? String,
            let summary = try? AppPushEncryption.decryptSummary(envelope),
            let content = request.content.mutableCopy() as? UNMutableNotificationContent
        else {
            contentHandler(request.content)
            return
        }

        if let sender = summary.sender {
            content.title = sender
        }
        if let body = summary.body {
            content.body = body
        }
        contentHandler(content)
    }

    override func serviceExtensionTimeWillExpire() {}
}
