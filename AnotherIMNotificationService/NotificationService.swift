import UserNotifications

final class NotificationService: UNNotificationServiceExtension {
    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        // TODO: Restore XMPP quick-fetch after XEP-0357 and the dedicated NSE profile land in another-xmpp-c.
        contentHandler(request.content)
    }

    override func serviceExtensionTimeWillExpire() {}
}

#if false
    // TODO: Restore after XEP-0357 and the dedicated pure-C NSE profile land.
    import Foundation
    import os
    import UserNotifications

    final class NotificationService: UNNotificationServiceExtension, @unchecked Sendable {
        private static let realFilteringEnabled = false

        private let logger = Logger(
            subsystem: "im.narayana.anotherim.ios.NotificationService",
            category: "NotificationService"
        )
        private let finishLock = NSLock()

        private var contentHandler: ((UNNotificationContent) -> Void)?
        private var bestAttemptContent: UNMutableNotificationContent?
        private var didFinish = false

        override func didReceive(
            _ request: UNNotificationRequest,
            withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
        ) {
            logger.info("NSE received notification")
            self.contentHandler = contentHandler

            guard let bestAttemptContent = request.content.mutableCopy() as? UNMutableNotificationContent else {
                logger.warning("NSE failed to create mutable notification content")
                finish(decision: .showOriginal)
                return
            }

            self.bestAttemptContent = bestAttemptContent

            Task { [weak self] in
                guard let self else { return }
                let decision = await self.classify()
                self.finish(decision: decision)
            }
        }

        override func serviceExtensionTimeWillExpire() {
            logger.warning("NSE time will expire")
            finish(decision: .suppress(reason: .timeout))
        }

        private func classify() async -> NotificationInterceptionDecision {
            let probe = AppBackgroundVaultAccess.probe()
            logger.info(
                "NSE vault probe header=\(probe.hasHeader) backgroundKey=\(probe.hasBackgroundVaultKey) keySize=\(probe.backgroundVaultKeySize ?? 0)"
            )

            guard probe.isReadyForBackgroundUnlock else {
                return .suppress(reason: .vaultUnavailable)
            }

            let result = await NotificationExtensionSyncWorker().run()
            logger.info(
                "NSE sync result calls=\(result.calls.count) messages=\(result.messages.count) subscriptions=\(result.subscriptionRequests.count) failures=\(result.failures.count)"
            )
            return NotificationExtensionClassifier().classify(result)
        }

        private func finish(decision: NotificationInterceptionDecision) {
            let handler: ((UNNotificationContent) -> Void)?
            let originalContent: UNMutableNotificationContent

            finishLock.lock()

            guard !didFinish else {
                finishLock.unlock()
                logger.warning("NSE finish ignored because content was already delivered")
                return
            }

            didFinish = true
            handler = contentHandler
            originalContent = bestAttemptContent?.mutableCopy() as? UNMutableNotificationContent
                ?? UNMutableNotificationContent()

            finishLock.unlock()

            guard let handler else {
                logger.warning("NSE finish ignored because content handler is missing")
                return
            }

            switch decision {
            case .suppress(let reason):
                logger.info("NSE decision suppress: \(reason.description, privacy: .public)")
                handler(suppressedContent(reason: reason, originalContent: originalContent))

            case .showOriginal:
                logger.info("NSE decision show original")
                handler(originalContent)

            case .showMessage(let replacement):
                logger.info("NSE decision show message")
                handler(replacedContent(
                    title: replacement.title,
                    body: replacement.body,
                    originalContent: originalContent
                ))

            case .showSubscription(let title, let body):
                logger.info("NSE decision show subscription")
                handler(replacedContent(title: title, body: body, originalContent: originalContent))

            case .reportCall:
                logger.info("NSE decision show mocked incoming call")
                handler(replacedContent(
                    title: "IncomingCall",
                    body: "IncomingCall",
                    originalContent: originalContent
                ))
            }
        }

        private func suppressedContent(
            reason: NotificationSuppressionReason,
            originalContent: UNMutableNotificationContent
        ) -> UNNotificationContent {
            guard Self.realFilteringEnabled else {
                return replacedContent(
                    title: "[MOCK SUPPRESSED]",
                    body: reason.description,
                    originalContent: originalContent
                )
            }

            return UNMutableNotificationContent()
        }

        private func replacedContent(
            title: String,
            body: String,
            originalContent: UNMutableNotificationContent
        ) -> UNNotificationContent {
            let content = originalContent.mutableCopy() as? UNMutableNotificationContent
                ?? UNMutableNotificationContent()
            content.title = title
            content.subtitle = ""
            content.body = body
            return content
        }
    }
#endif
