import Foundation

struct NotificationExtensionClassifier: Sendable {
    func classify(_ result: NotificationExtensionSyncResult) -> NotificationInterceptionDecision {
        if let call = result.calls.first {
            return .reportCall(call)
        }

        if !result.messages.isEmpty {
            return .showMessage(summary(for: result.messages))
        }

        if let subscriptionRequest = result.subscriptionRequests.first {
            return .showSubscription(
                title: "New contact request",
                body: subscriptionRequest.from
            )
        }

        if result.failures.isEmpty {
            return .suppress(reason: .noImportantChanges)
        }

        return .suppress(reason: .syncFailed(result.failures.map(\.reason).joined(separator: "; ")))
    }

    private func summary(for messages: [NotificationExtensionMessageCandidate]) -> NotificationExtensionContentReplacement {
        guard messages.count > 1 else {
            let message = messages[0]
            return NotificationExtensionContentReplacement(
                title: message.dialogId,
                body: message.body
            )
        }

        let owners = Set(messages.map(\.owner)).count
        let dialogs = Set(messages.map(\.dialogId)).count
        let accountText = owners == 1 ? "1 account" : "\(owners) accounts"
        let dialogText = dialogs == 1 ? "1 chat" : "\(dialogs) chats"

        return NotificationExtensionContentReplacement(
            title: "New messages",
            body: "\(messages.count) new messages in \(dialogText), \(accountText)"
        )
    }
}

enum NotificationInterceptionDecision: Sendable {
    case suppress(reason: NotificationSuppressionReason)
    case showOriginal
    case showMessage(NotificationExtensionContentReplacement)
    case showSubscription(title: String, body: String)
    case reportCall(NotificationExtensionCallCandidate)
}

struct NotificationExtensionContentReplacement: Sendable {
    let title: String
    let body: String
}

enum NotificationSuppressionReason: CustomStringConvertible, Sendable {
    case vaultUnavailable
    case backgroundUnlockFailed(String)
    case noImportantChanges
    case syncFailed(String)
    case timeout

    var description: String {
        switch self {
        case .vaultUnavailable:
            "Vault unavailable"

        case .backgroundUnlockFailed(let message):
            "Background unlock failed: \(message)"

        case .noImportantChanges:
            "No important changes"

        case .syncFailed(let message):
            "Sync failed: \(message)"

        case .timeout:
            "Classification timed out"
        }
    }
}
