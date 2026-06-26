import os
import UserNotifications

final class NotificationService: UNNotificationServiceExtension {
    private let logger = Logger(
        subsystem: "im.narayana.anotherim.ios.NotificationService",
        category: "NotificationService"
    )

    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var bestAttemptContent: UNMutableNotificationContent?

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        logger.info("NSE received notification")
        self.contentHandler = contentHandler

        guard let bestAttemptContent = request.content.mutableCopy() as? UNMutableNotificationContent else {
            logger.warning("NSE failed to create mutable notification content")
            contentHandler(request.content)
            return
        }

        self.bestAttemptContent = bestAttemptContent
        logger.info("NSE delivered notification content unchanged")
        contentHandler(bestAttemptContent)
    }

    override func serviceExtensionTimeWillExpire() {
        logger.warning("NSE time will expire")

        guard let contentHandler, let bestAttemptContent else {
            return
        }

        contentHandler(bestAttemptContent)
    }
}
