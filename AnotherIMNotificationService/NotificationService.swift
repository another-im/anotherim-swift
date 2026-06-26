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
        finish(decision: .showOriginal)
    }

    private func classify() async -> NotificationInterceptionDecision {
        let probe = AppBackgroundVaultAccess.probe()
        logger.info(
            "NSE vault probe header=\(probe.hasHeader) backgroundKey=\(probe.hasBackgroundVaultKey) keySize=\(probe.backgroundVaultKeySize ?? 0)"
        )

        guard probe.isReadyForBackgroundUnlock else {
            return .suppress(reason: .vaultUnavailable)
        }

        do {
            let vault = try AccountsVault.makeDefault()
            let accountsCount = try await vault.backgroundAccountsCount()
            logger.info("NSE background unlock succeeded accounts=\(accountsCount)")
            return .showMessage(
                title: "[MOCK ACCOUNTS OK]",
                body: "accounts: \(accountsCount)"
            )
        } catch {
            logger.error("NSE background unlock failed: \(String(describing: error), privacy: .public)")
            return .suppress(reason: .backgroundUnlockFailed(String(describing: error)))
        }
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

        case .showMessage(let title, let body):
            logger.info("NSE decision show message")
            handler(replacedContent(title: title, body: body, originalContent: originalContent))

        case .showSubscription(let title, let body):
            logger.info("NSE decision show subscription")
            handler(replacedContent(title: title, body: body, originalContent: originalContent))

        case .reportCall:
            // Real CallKit reporting will be added after background unlock/runtime exists.
            logger.info("NSE decision report call mock")
            handler(replacedContent(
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
    case backgroundUnlockFailed(String)
    case noImportantChanges
    case timeout

    var description: String {
        switch self {
        case .vaultUnavailable:
            "Vault unavailable"

        case .backgroundUnlockFailed(let message):
            "Background unlock failed: \(message)"

        case .noImportantChanges:
            "No important changes"

        case .timeout:
            "Classification timed out"
        }
    }
}
