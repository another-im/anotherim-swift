@preconcurrency import CallKit
import Foundation

final class NotificationExtensionCallKitReporter: NSObject, CXProviderDelegate, @unchecked Sendable {
    private let provider: CXProvider

    override init() {
        let config = CXProviderConfiguration()
        config.includesCallsInRecents = false
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        config.supportedHandleTypes = [.generic]
        config.supportsVideo = true

        provider = CXProvider(configuration: config)
        super.init()
        provider.setDelegate(self, queue: nil)
    }

    func report(_ call: NotificationExtensionCallCandidate) async -> String? {
        await withCheckedContinuation { continuation in
            let update = CXCallUpdate()
            update.remoteHandle = CXHandle(type: .generic, value: call.from)
            update.hasVideo = call.media == "video"
            update.localizedCallerName = call.from

            provider.reportNewIncomingCall(with: call.callId, update: update) { error in
                continuation.resume(returning: error.map { String(describing: $0) })
            }
        }
    }

    func provider(_: CXProvider, perform action: CXAnswerCallAction) {
        action.fulfill()
    }

    func provider(_: CXProvider, perform action: CXEndCallAction) {
        action.fulfill()
    }

    func providerDidReset(_: CXProvider) {}
}
