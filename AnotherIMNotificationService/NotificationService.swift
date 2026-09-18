import UserNotifications

final class NotificationService: UNNotificationServiceExtension {
    private let logger = AppLogger()

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        defer { logger.flush() }

        logger.log(
            "[nse]",
            .trace,
            "notification received",
            [
                "identifier": request.identifier,
                "payload": String(describing: request.content.userInfo)
            ]
        )

        guard let envelope = request.content.userInfo["fpushEncrypted"] as? String else {
            logger.log("[nse]", .warn, "encrypted envelope missing")
            contentHandler(request.content)
            return
        }

        let summary: AppPushSummary
        do {
            summary = try AppPushEncryption.decryptSummary(envelope)
            logger.log("[nse]", .trace, "push summary decrypted", summary.fields)
        } catch {
            logger.log(
                "[nse]",
                .error,
                "push summary decryption failed",
                [
                    "envelope": envelope,
                    "error": String(describing: error)
                ]
            )
            contentHandler(request.content)
            return
        }

        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            logger.log("[nse]", .error, "mutable notification content unavailable")
            contentHandler(request.content)
            return
        }

        if let sender = summary.sender {
            content.title = sender
        }
        if let body = summary.body {
            content.body = body
        }
        logger.log(
            "[nse]",
            .trace,
            "notification content updated",
            [
                "body": content.body,
                "title": content.title
            ]
        )
        contentHandler(content)
    }

    override func serviceExtensionTimeWillExpire() {
        logger.log("[nse]", .warn, "service extension time will expire")
        logger.flush()
    }
}
