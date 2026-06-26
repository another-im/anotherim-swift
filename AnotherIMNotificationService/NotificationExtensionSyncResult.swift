import CryptoKit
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

    var callId: UUID {
        let seed = "\(owner)|\(from)|\(sid)"
        let digest = SHA256.hash(data: Data(seed.utf8))
        let bytes = Array(digest.prefix(16))

        return UUID(uuid: (
            bytes[0],
            bytes[1],
            bytes[2],
            bytes[3],
            bytes[4],
            bytes[5],
            (bytes[6] & 0x0F) | 0x40,
            bytes[7],
            (bytes[8] & 0x3F) | 0x80,
            bytes[9],
            bytes[10],
            bytes[11],
            bytes[12],
            bytes[13],
            bytes[14],
            bytes[15]
        ))
    }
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
