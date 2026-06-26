import os
import UserNotifications

final class NotificationService: UNNotificationServiceExtension {
    private static let realFilteringEnabled = false

    private let logger = Logger(
        subsystem: "im.narayana.anotherim.ios.NotificationService",
        category: "NotificationService"
    )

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
            didFinish = true
            contentHandler(request.content)
            return
        }

        self.bestAttemptContent = bestAttemptContent

        let decision = classify(request: request, originalContent: bestAttemptContent)
        finish(decision: decision, originalContent: bestAttemptContent)
    }

    override func serviceExtensionTimeWillExpire() {
        logger.warning("NSE time will expire")

        guard let bestAttemptContent else {
            finish(decision: .showOriginal, originalContent: UNMutableNotificationContent())
            return
        }

        finish(decision: .showOriginal, originalContent: bestAttemptContent)
    }

    private func classify(
        request _: UNNotificationRequest,
        originalContent _: UNMutableNotificationContent
    ) -> NotificationInterceptionDecision {
        let probe = AppBackgroundVaultAccess.probe()
        logger.info(
            "NSE vault probe header=\(probe.hasHeader) backgroundKey=\(probe.hasBackgroundVaultKey) keySize=\(probe.backgroundVaultKeySize ?? 0)"
        )

        guard probe.isReadyForBackgroundUnlock else {
            return .suppress(reason: .vaultUnavailable)
        }

        return .showMessage(
            title: "[MOCK VAULT OK]",
            body: "NSE can read shared vault material"
        )
    }

    private func finish(
        decision: NotificationInterceptionDecision,
        originalContent: UNMutableNotificationContent
    ) {
        guard !didFinish else {
            logger.warning("NSE finish ignored because content was already delivered")
            return
        }

        guard let contentHandler else {
            logger.warning("NSE finish ignored because content handler is missing")
            return
        }

        didFinish = true

        switch decision {
        case .suppress(let reason):
            logger.info("NSE decision suppress: \(reason.description, privacy: .public)")
            contentHandler(suppressedContent(reason: reason, originalContent: originalContent))

        case .showOriginal:
            logger.info("NSE decision show original")
            contentHandler(originalContent)

        case .showMessage(let title, let body):
            logger.info("NSE decision show message")
            contentHandler(replacedContent(title: title, body: body, originalContent: originalContent))

        case .showSubscription(let title, let body):
            logger.info("NSE decision show subscription")
            contentHandler(replacedContent(title: title, body: body, originalContent: originalContent))

        case .reportCall:
            // Real CallKit reporting will be added after background unlock/runtime exists.
            logger.info("NSE decision report call mock")
            contentHandler(replacedContent(
                title: "[MOCK CALL]",
                body: "Incoming call classification branch reached",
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

private enum NotificationInterceptionDecision {
    case suppress(reason: NotificationSuppressionReason)
    case showOriginal
    case showMessage(title: String, body: String)
    case showSubscription(title: String, body: String)
    case reportCall
}

private enum NotificationSuppressionReason: CustomStringConvertible {
    case vaultUnavailable
    case noImportantChanges
    case timeout

    var description: String {
        switch self {
        case .vaultUnavailable:
            "Vault unavailable"
        case .noImportantChanges:
            "No important changes"
        case .timeout:
            "Classification timed out"
        }
    }
}
