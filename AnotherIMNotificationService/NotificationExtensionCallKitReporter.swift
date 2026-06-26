@preconcurrency import CallKit
import Foundation

struct NotificationExtensionCallKitReporter: Sendable {
    func report(_ call: NotificationExtensionCallCandidate) async -> String? {
        await withCheckedContinuation { continuation in
            CXProvider.reportNewIncomingVoIPPushPayload(call.voipPushPayload) { error in
                continuation.resume(returning: error.map(Self.describe))
            }
        }
    }

    private static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain)(\(nsError.code)): \(nsError.localizedDescription)"
    }
}

private extension NotificationExtensionCallCandidate {
    var voipPushPayload: [AnyHashable: Any] {
        [
            "another.im": [
                "type": "incoming-call",
                "owner": owner,
                "from": from,
                "sid": sid,
                "media": media,
                "callId": callId.uuidString
            ]
        ]
    }
}
