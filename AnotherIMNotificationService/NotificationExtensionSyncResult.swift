import Foundation

struct NotificationExtensionSyncResult: Sendable {
    var calls: [NotificationExtensionCallCandidate] = []
    var messages: [NotificationExtensionMessageCandidate] = []
    var subscriptionRequests: [NotificationExtensionSubscriptionCandidate] = []
    var failures: [NotificationExtensionSyncFailure] = []

    var hasImportantEvents: Bool {
        !calls.isEmpty || !messages.isEmpty || !subscriptionRequests.isEmpty
    }

    mutating func merge(_ result: NotificationExtensionSyncResult) {
        calls.append(contentsOf: result.calls)
        messages.append(contentsOf: result.messages)
        subscriptionRequests.append(contentsOf: result.subscriptionRequests)
        failures.append(contentsOf: result.failures)
    }
}

struct NotificationExtensionCallCandidate: Sendable {
    let owner: String
    let from: String
    let sid: String
    let media: String
}

struct NotificationExtensionMessageCandidate: Sendable, Hashable {
    let owner: String
    let dialogId: String
    let messageId: String
    let body: String
}

struct NotificationExtensionSubscriptionCandidate: Sendable {
    let owner: String
    let from: String
}

struct NotificationExtensionSyncFailure: Sendable {
    let owner: String
    let reason: String
}
