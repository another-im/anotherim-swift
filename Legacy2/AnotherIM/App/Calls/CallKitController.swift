import AVFoundation
import CallKit
import Foundation

final class CallKitController: NSObject, CXProviderDelegate {
    enum Event {
        case start(UUID)
        case answer(UUID)
        case end(UUID)
        case failed(UUID, String)
        case audioSession(Bool)
        case reset
    }

    private let provider: CXProvider
    private let controller = CXCallController()
    private let continuation: AsyncStream<Event>.Continuation
    let events: AsyncStream<Event>

    override init() {
        let config = CXProviderConfiguration()
        config.includesCallsInRecents = false
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        config.supportedHandleTypes = [.generic]
        config.supportsVideo = true

        provider = CXProvider(configuration: config)
        let stream = AsyncStream.makeStream(of: Event.self, bufferingPolicy: .unbounded)
        events = stream.stream
        continuation = stream.continuation
        super.init()
        provider.setDelegate(self, queue: nil)
    }

    func start(_ call: Call) {
        let action = CXStartCallAction(call: call.id, handle: handle(for: call))
        action.isVideo = call.isVideo
        action.contactIdentifier = call.peer.rawValue
        request(CXTransaction(action: action), call.id)
    }

    func answer(_ call: Call) {
        request(CXTransaction(action: CXAnswerCallAction(call: call.id)), call.id)
    }

    func end(_ call: Call) {
        request(CXTransaction(action: CXEndCallAction(call: call.id)), call.id)
    }

    func reportIncoming(_ call: Call) {
        let update = CXCallUpdate()
        update.remoteHandle = handle(for: call)
        update.hasVideo = call.isVideo
        let continuation = continuation

        provider.reportNewIncomingCall(with: call.id, update: update) { error in
            if let error {
                continuation.yield(.failed(call.id, String(describing: error)))
            }
        }
    }

    func reportConnecting(_ call: Call) {
        provider.reportOutgoingCall(with: call.id, startedConnectingAt: Date())
    }

    func reportConnected(_ call: Call) {
        guard call.direction == .outgoing else { return }
        provider.reportOutgoingCall(with: call.id, connectedAt: Date())
    }

    func reportEnded(_ call: Call) {
        provider.reportCall(with: call.id, endedAt: Date(), reason: .remoteEnded)
    }

    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: Date())
        action.fulfill()
        continuation.yield(.start(action.callUUID))
    }

    func provider(_: CXProvider, perform action: CXAnswerCallAction) {
        action.fulfill()
        continuation.yield(.answer(action.callUUID))
    }

    func provider(_: CXProvider, perform action: CXEndCallAction) {
        action.fulfill()
        continuation.yield(.end(action.callUUID))
    }

    func provider(_: CXProvider, didActivate _: AVAudioSession) {
        continuation.yield(.audioSession(true))
    }

    func provider(_: CXProvider, didDeactivate _: AVAudioSession) {
        continuation.yield(.audioSession(false))
    }

    func providerDidReset(_: CXProvider) {
        continuation.yield(.reset)
    }

    func provider(_: CXProvider, timedOutPerforming action: CXAction) {
        guard let action = action as? CXCallAction else { return }
        continuation.yield(.failed(action.callUUID, "CallKit action timed out"))
    }

    private func request(_ transaction: CXTransaction, _ callId: UUID) {
        let continuation = continuation
        controller.request(transaction) { error in
            if let error {
                continuation.yield(.failed(callId, String(describing: error)))
            }
        }
    }

    private func handle(for call: Call) -> CXHandle {
        CXHandle(type: .generic, value: call.name)
    }
}
